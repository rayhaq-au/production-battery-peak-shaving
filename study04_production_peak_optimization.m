function result = study04_production_peak_optimization(maxDelay_h, writeReport)
% Minimize the production peak using discrete batch start times.
% Set writeReport to false for a calculation without figures or exports.

%% Load production data and set the permitted delay per batch
if nargin < 1, maxDelay_h = 2; end
if nargin < 2, writeReport = true; end
validateattributes(maxDelay_h, {'numeric'}, ...
    {'scalar', 'real', 'finite', 'nonnegative'});
projectDir = fileparts(mfilename('fullpath'));
resultsDir = fullfile(projectDir, 'results');
sourceFile = fullfile(resultsDir, 'step1_factory.mat');
assert(isfile(sourceFile), 'Run study01_factory_load.m first.');
assert(exist('intlinprog', 'file') == 2, ...
    'Production scheduling requires Optimization Toolbox (intlinprog).');
factory = load(sourceFile);
jobs = factory.jobs;
machineNames = factory.machineNames;
dt_h = factory.dt_h;
t_h = factory.t_h(:);
base_kW = factory.base_kW(:);
N = numel(t_h);
nJobs = height(jobs);
nMachines = numel(machineNames);
tol = 1e-5;
assert(nJobs > 0 && numel(base_kW) == N && all(isfinite(base_kW)) && ...
    all(base_kW >= 0), 'Check the job list and background demand.');
assert(all(jobs.MachineID == round(jobs.MachineID) & ...
    jobs.MachineID >= 1 & jobs.MachineID <= nMachines), ...
    'Each batch needs a valid machine ID.');
assert(all(isfinite(jobs.Power_kW) & jobs.Power_kW >= 0), ...
    'Machine powers must be finite and nonnegative.');
assert(all(jobs.Duration_h > 0 & jobs.PlannedStart_h >= 0) && ...
    all(abs(jobs.Duration_h / dt_h - round(jobs.Duration_h / dt_h)) < 1e-8) && ...
    all(abs(jobs.PlannedStart_h / dt_h - round(jobs.PlannedStart_h / dt_h)) < 1e-8), ...
    'Planned starts and positive durations must align with the time grid.');

%% Build the feasible starts and their machine and power requirements
startOptions = enumerate_batch_start_times(factory, maxDelay_h);
baselineFactory_kW = startOptions.plannedFactory_kW;
baselinePeak_kW = max(baselineFactory_kW);
nOptions = numel(startOptions.job);

%% Define the decisions and minimize the factory peak
% Each startChoice is binary: 1 = use this start option; 0 = do not use it.
startChoice = optimvar('startChoice', nOptions, 1, ...
    'Type', 'integer', 'LowerBound', 0, 'UpperBound', 1);
peak = optimvar('peak_kW', 1, 1, 'LowerBound', max(base_kW), ...
    'UpperBound', baselinePeak_kW);
factoryDemand = base_kW + startOptions.powerByTime * startChoice;
problem = optimproblem('ObjectiveSense', 'minimize');
problem.Objective = peak;
problem.Constraints.runEachJobOnce = startOptions.choiceByJob * startChoice == ones(nJobs, 1);
problem.Constraints.machineAvailability = ...
    startOptions.machineOccupancy * startChoice <= ones(nMachines * N, 1);
problem.Constraints.limitPeak = factoryDemand <= peak;

%% Solve the scheduling problem, then minimize unnecessary total delay
options = optimoptions('intlinprog', 'Display', 'off', ...
    'RelativeGapTolerance', 0, 'AbsoluteGapTolerance', 1e-6);
[solution, minimumPeak_kW, peakExitflag, peakSolverInfo] = ...
    solve(problem, 'Solver', 'intlinprog', 'Options', options);
if double(peakExitflag) ~= 1
    error('Step4:PeakSolveFailed', ...
        'Peak minimization did not reach an optimum: %s', ...
        char(string(peakExitflag)));
end

problem.Constraints.fixedPeak = peak == minimumPeak_kW;
problem.Objective = startOptions.delay_h' * startChoice;
[solution, totalDelay_h, delayExitflag, delaySolverInfo] = ...
    solve(problem, 'Solver', 'intlinprog', 'Options', options);
if double(delayExitflag) ~= 1
    error('Step4:DelaySolveFailed', ...
        'Delay minimization did not reach an optimum: %s', ...
        char(string(delayExitflag)));
end

%% Decode chosen starts and independently rebuild the complete schedule
assert(all(abs(solution.startChoice - round(solution.startChoice)) < tol), ...
    'The solver did not return integer start decisions.');
chosen = round(solution.startChoice);
assert(all(startOptions.choiceByJob * chosen == 1), 'Every batch must start exactly once.');
start_h = zeros(nJobs, 1);
selectedOptions = find(chosen == 1);
start_h(startOptions.job(selectedOptions)) = startOptions.start_h(selectedOptions);
finish_h = start_h + jobs.Duration_h;
delay_h = start_h - jobs.PlannedStart_h;
assert(all(delay_h >= -tol & delay_h <= maxDelay_h + tol), ...
    'An optimized start violates the permitted delay.');
assert(all(finish_h <= jobs.Due_h + tol & finish_h <= factory.horizon_h + tol), ...
    'An optimized batch misses its deadline or the daily horizon.');

machine_kW = zeros(N, nMachines);
occupied = false(N, nMachines);
for j = 1:nJobs
    firstSlot = round(start_h(j) / dt_h) + 1;
    durationSlots = round(jobs.Duration_h(j) / dt_h);
    slots = firstSlot:(firstSlot + durationSlots - 1);
    m = jobs.MachineID(j);
    assert(~any(occupied(slots, m)), 'Optimized batches overlap on a machine.');
    occupied(slots, m) = true;
    machine_kW(slots, m) = jobs.Power_kW(j);
end

factory_kW = base_kW + sum(machine_kW, 2);
peak_kW = max(factory_kW);
energy_kWh = sum(factory_kW) * dt_h;
baselineEnergy_kWh = sum(baselineFactory_kW) * dt_h;
expectedEnergy_kWh = sum(base_kW) * dt_h + ...
    sum(jobs.Power_kW .* jobs.Duration_h);
assert(abs(peak_kW - minimumPeak_kW) < tol, ...
    'The rebuilt schedule does not match the optimized peak.');
assert(abs(energy_kWh - expectedEnergy_kWh) < tol && ...
    abs(energy_kWh - baselineEnergy_kWh) < tol, ...
    'Scheduling must preserve all batch durations, powers, and daily energy.');
assert(abs(sum(delay_h) - totalDelay_h) < tol, 'Total delay accounting failed.');
assert(peak_kW <= baselinePeak_kW + tol, 'Delays should not worsen the optimum.');

machineLabel = string(machineNames(jobs.MachineID));
machineLabel = machineLabel(:);
scheduleTable = table(jobs.JobID, machineLabel, jobs.PlannedStart_h, ...
    start_h, delay_h, finish_h, jobs.Due_h, 'VariableNames', ...
    {'JobID', 'Machine', 'PlannedStart_h', 'OptimizedStart_h', ...
     'Delay_h', 'Finish_h', 'Due_h'});
targetMet = peak_kW <= factory.peakTarget_kW + tol;

%% Return the computed schedule for this delay
result.sourceFile = sourceFile;
result.jobs = jobs;
result.machineNames = machineNames;
result.maxDelay_h = maxDelay_h;
result.dt_h = dt_h;
result.t_h = t_h;
result.start_h = start_h;
result.finish_h = finish_h;
result.delay_h = delay_h;
result.totalDelay_h = sum(delay_h);
result.schedule = scheduleTable;
result.base_kW = base_kW;
result.machine_kW = machine_kW;
result.factory_kW = factory_kW;
result.peak_kW = peak_kW;
result.energy_kWh = energy_kWh;
result.baselineFactory_kW = baselineFactory_kW;
result.baselinePeak_kW = baselinePeak_kW;
result.baselineEnergy_kWh = baselineEnergy_kWh;
result.peakReduction_kW = baselinePeak_kW - peak_kW;
result.peakTarget_kW = factory.peakTarget_kW;
result.targetMetWithoutBattery = targetMet;
result.peakExitflag = double(peakExitflag);
result.delayExitflag = double(delayExitflag);
result.peakSolverInfo = peakSolverInfo;
result.delaySolverInfo = delaySolverInfo;
if ~writeReport
    return
end

%% Display and save the scenario report
fprintf('\nProduction scheduling with no storage\n');
fprintf('Permitted delay per batch: %.2f hours\n', maxDelay_h);
fprintf('Scheduling time step: %.0f minutes\n', dt_h * 60);
fprintf('Original factory peak: %.2f kW\n', baselinePeak_kW);
fprintf('Optimized factory peak: %.2f kW\n', peak_kW);
fprintf('Peak reduction: %.2f kW\n', baselinePeak_kW - peak_kW);
fprintf('Daily electricity before/after: %.2f / %.2f kWh\n', ...
    baselineEnergy_kWh, energy_kWh);
fprintf('Completed batches: %d\n', nJobs);
fprintf('Total delay across all batches: %.2f job-hours\n', sum(delay_h));
if targetMet
    fprintf('%.0f kW target met without a battery: YES\n', factory.peakTarget_kW);
else
    fprintf('%.0f kW target met without a battery: NO\n', factory.peakTarget_kW);
end
fprintf('Solver status: OPTIMAL\n');
fprintf('Batch, deadline, machine, and energy checks: PASSED\n');
disp(scheduleTable);

% Plot the demand comparison and batch-by-batch start-time changes.
stateTime_h = [t_h; factory.horizon_h];
fig = figure('Color', 'w', 'Name', 'Production peak optimization', ...
    'Position', [100 100 1100 850]);
subplot(2, 1, 1);
stairs(stateTime_h, [baselineFactory_kW; baselineFactory_kW(end)], ...
    'Color', [0.55 0.55 0.55], 'LineWidth', 1.4);
hold on;
stairs(stateTime_h, [factory_kW; factory_kW(end)], ...
    'Color', [0.00 0.45 0.20], 'LineWidth', 1.7);
yline(factory.peakTarget_kW, '--r');
set(gca, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
xlim([0 factory.horizon_h]); grid on;
xlabel('Time of day (hours)', 'Color', 'k');
ylabel('Factory demand (kW)', 'Color', 'k');
title(sprintf('Up to %.2f h delay per batch | Peak %.0f to %.0f kW', ...
    maxDelay_h, baselinePeak_kW, peak_kW), 'Color', 'k');
legend({'Original plan', 'Optimized plan', 'Grid target'}, ...
    'Location', 'northeast', 'TextColor', 'k', 'Color', 'w');

subplot(2, 1, 2);
hold on;
for j = 1:nJobs
    y = j + [0.03 0.03 0.27 0.27];
    x = jobs.PlannedStart_h(j) + [0 jobs.Duration_h(j) jobs.Duration_h(j) 0];
    originalBar = patch(x, y, [0.80 0.80 0.80], 'EdgeColor', [0.50 0.50 0.50]);
    y = j + [-0.27 -0.27 -0.03 -0.03];
    x = start_h(j) + [0 jobs.Duration_h(j) jobs.Duration_h(j) 0];
    optimizedBar = patch(x, y, [0.10 0.50 0.85], 'EdgeColor', [0.00 0.30 0.60]);
end
set(gca, 'Color', 'w', 'XColor', 'k', 'YColor', 'k', 'YDir', 'reverse');
yticks(1:nJobs);
yticklabels(compose('J%d: %s', jobs.JobID, machineLabel));
ylim([0.5 nJobs + 0.5]);
xlim([max(0, min(jobs.PlannedStart_h) - 1), ...
    min(factory.horizon_h, max([finish_h; jobs.PlannedStart_h + jobs.Duration_h]) + 1)]);
grid on;
xlabel('Time of day (hours)', 'Color', 'k');
ylabel('Batch and machine', 'Color', 'k');
title('Same batches and durations, with optimized start times', 'Color', 'k');
legend([originalBar optimizedBar], {'Original', 'Optimized'}, ...
    'Location', 'northeastoutside', 'TextColor', 'k', 'Color', 'w');

scenarioName = sprintf('step4_delay%g', maxDelay_h);
save(fullfile(resultsDir, [scenarioName '.mat']), 'result');
exportgraphics(fig, fullfile(resultsDir, [scenarioName '.png']), 'Resolution', 120);
end
