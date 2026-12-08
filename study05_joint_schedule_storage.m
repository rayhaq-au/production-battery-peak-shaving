function result = study05_joint_schedule_storage(maxDelay_h, peakTarget_kW, batteryPower_kW, writeReport)
% Optimize batch start times and nominal battery capacity jointly.
% Inputs are maximum delay (h), target grid demand (kW), and battery power (kW).

%% Load the factory and choose the experiment settings
projectDir = fileparts(mfilename('fullpath'));
resultsDir = fullfile(projectDir, 'results');
sourceFile = fullfile(resultsDir, 'step1_factory.mat');
assert(isfile(sourceFile), 'Run study01_factory_load.m first.');
assert(exist('intlinprog', 'file') == 2, ...
    'Joint scheduling and sizing require Optimization Toolbox (intlinprog).');
factory = load(sourceFile);
if nargin < 1, maxDelay_h = 1; end
if nargin < 2, peakTarget_kW = factory.peakTarget_kW; end
if nargin < 3, batteryPower_kW = 100; end
if nargin < 4, writeReport = true; end
validateattributes(maxDelay_h, {'numeric'}, {'real', 'finite', 'scalar', 'nonnegative'});
validateattributes(peakTarget_kW, {'numeric'}, {'real', 'finite', 'scalar', 'nonnegative'});
validateattributes(batteryPower_kW, {'numeric'}, {'real', 'finite', 'scalar', 'nonnegative'});

jobs = factory.jobs;
t_h = factory.t_h(:);
dt_h = factory.dt_h;
N = numel(t_h);
startOptions = enumerate_batch_start_times(factory, maxDelay_h);
nOptions = numel(startOptions.job);

etaCharge = 0.95;
etaDischarge = 0.95;
socMin = 0.10;
socMax = 0.90;
socInitial = 0.90;
% Illustrative wear proxy per kWh of total AC charging + discharging.
wearRate_EUR_per_kWh = 0.02;

%% Combine the scheduling decisions with the battery decisions
startChoice = optimvar('startChoice', nOptions, 1, 'Type', 'integer', ...
    'LowerBound', 0, 'UpperBound', 1);
capacity = optimvar('capacity_kWh', 1, 1, 'LowerBound', 0);
charge = optimvar('charge_kW', N, 1, 'LowerBound', 0);
discharge = optimvar('discharge_kW', N, 1, 'LowerBound', 0);
energy = optimvar('energy_kWh', N + 1, 1, 'LowerBound', 0);
chargeMode = optimvar('chargeMode', N, 1, 'Type', 'integer', ...
    'LowerBound', 0, 'UpperBound', 1);

factoryDemand = factory.base_kW(:) + startOptions.powerByTime * startChoice;
gridDemand = factoryDemand + charge - discharge;
throughput = sum(charge + discharge) * dt_h;

problem = optimproblem('ObjectiveSense', 'minimize');
problem.Objective = capacity;
problem.Constraints.startOnce = startOptions.choiceByJob * startChoice == 1;
problem.Constraints.machineAvailability = startOptions.machineOccupancy * startChoice <= 1;
problem.Constraints.gridLimit = gridDemand <= peakTarget_kW;
problem.Constraints.noExport = gridDemand >= 0;
% chargeMode = 1 permits charging; 0 permits discharging. Both permit idle.
problem.Constraints.chargeLimit = charge <= batteryPower_kW * chargeMode;
problem.Constraints.dischargeLimit = discharge <= batteryPower_kW * (1 - chargeMode);
problem.Constraints.socLower = energy >= socMin * capacity;
problem.Constraints.socUpper = energy <= socMax * capacity;
problem.Constraints.energyBalance = energy(2:end) == energy(1:end-1) + ...
    etaCharge * charge * dt_h - discharge * dt_h / etaDischarge;
problem.Constraints.initialSOC = energy(1) == socInitial * capacity;
problem.Constraints.finalSOC = energy(end) == energy(1);

%% Minimize capacity, then cycling, then total delay
% Separate solves preserve each earlier objective before minimizing the next.
solverOptions = optimoptions('intlinprog', 'Display', 'off', ...
    'RelativeGapTolerance', 0, 'AbsoluteGapTolerance', 1e-6);
[~, minCapacity_kWh, capacityInfo] = solveJointStage(problem, solverOptions, ...
    'minimum capacity');
problem.Constraints.fixCapacity = capacity == minCapacity_kWh;
% A positive constant wear rate means lowest throughput = lowest wear cost.
problem.Objective = throughput;
[~, minThroughput_kWh] = solveJointStage(problem, solverOptions, 'minimum cycling');
problem.Constraints.fixThroughput = throughput == minThroughput_kWh;
problem.Objective = startOptions.delay_h' * startChoice;
[solution, ~] = solveJointStage(problem, solverOptions, 'minimum delay');

%% Solve the same sizing problem with the original start times locked
reference = optimproblem('ObjectiveSense', 'minimize');
reference.Objective = capacity;
reference.Constraints = rmfield(problem.Constraints, {'fixCapacity', 'fixThroughput'});
reference.Constraints.fixedStarts = startChoice == double(startOptions.planned);
[~, baselineCapacity_kWh, referenceFlag] = solve(reference, ...
    'Solver', 'intlinprog', 'Options', solverOptions);
if double(referenceFlag) == -2
    baselineCapacity_kWh = NaN; % The original schedule cannot meet these limits.
elseif double(referenceFlag) ~= 1
    error('Step5:ReferenceSolveFailed', ...
        'The original-schedule comparison ended with %s.', char(string(referenceFlag)));
end

%% Read the schedule and check production, grid demand, and battery energy
tol = 1e-5;
chosen = round(solution.startChoice);
assert(all(abs(chosen - solution.startChoice) <= tol) && ...
    all(startOptions.choiceByJob * chosen == 1), 'Invalid batch start decisions.');
assert(all(startOptions.machineOccupancy * chosen <= 1), ...
    'Two batches overlap on the same machine.');
selected = find(chosen);
start_h = zeros(height(jobs), 1);
start_h(startOptions.job(selected)) = startOptions.start_h(selected);
delay_h = start_h - jobs.PlannedStart_h;
finish_h = start_h + jobs.Duration_h;
assert(all(delay_h >= -tol & delay_h <= maxDelay_h + tol) && ...
    all(finish_h <= jobs.Due_h + tol & finish_h <= factory.horizon_h + tol), ...
    'A batch violates a delay limit, deadline, or the daily horizon.');

factory_kW = factory.base_kW(:) + startOptions.powerByTime * chosen;
factoryEnergy_kWh = sum(factory_kW) * dt_h;
assert(abs(factoryEnergy_kWh - sum(startOptions.plannedFactory_kW) * dt_h) < tol, ...
    'The schedule changed the total factory energy.');
charge_kW = solution.charge_kW;
discharge_kW = solution.discharge_kW;
grid_kW = factory_kW + charge_kW - discharge_kW;
energy_kWh = solution.energy_kWh;
capacity_kWh = max(0, solution.capacity_kWh);
throughput_kWh = sum(charge_kW + discharge_kW) * dt_h;
wearCost_EUR = wearRate_EUR_per_kWh * throughput_kWh;
assert(abs(capacity_kWh - minCapacity_kWh) < tol && ...
    abs(throughput_kWh - minThroughput_kWh) < tol, ...
    'A later solve changed an earlier optimized objective.');
assert(all(grid_kW >= -tol & grid_kW <= peakTarget_kW + tol), ...
    'Grid import violates its limits.');
assert(all(charge_kW >= -tol & charge_kW <= batteryPower_kW + tol) && ...
    all(discharge_kW >= -tol & discharge_kW <= batteryPower_kW + tol) && ...
    ~any(charge_kW > tol & discharge_kW > tol), 'Battery power check failed.');
assert(all(energy_kWh >= socMin * capacity_kWh - tol & ...
    energy_kWh <= socMax * capacity_kWh + tol) && ...
    abs(energy_kWh(1) - socInitial * capacity_kWh) < tol && ...
    abs(energy_kWh(end) - energy_kWh(1)) < tol, 'SOC check failed.');
assert(max(abs(diff(energy_kWh) - ...
    (etaCharge * charge_kW - discharge_kW / etaDischarge) * dt_h)) < tol, ...
    'Battery energy balance failed.');

soc = NaN(size(energy_kWh));       % SOC is undefined at zero capacity.
if capacity_kWh > tol
    soc = energy_kWh / capacity_kWh;
end
if ~isnan(baselineCapacity_kWh)
    baselineCapacity_kWh = max(0, baselineCapacity_kWh);
    assert(capacity_kWh <= baselineCapacity_kWh + tol, ...
        'Allowing delays raised the minimum capacity.');
end
capacityAvoided_kWh = baselineCapacity_kWh - capacity_kWh;
machine = string(factory.machineNames(jobs.MachineID));
schedule = table(jobs.JobID, machine(:), jobs.PlannedStart_h, start_h, ...
    delay_h, finish_h, jobs.Due_h, 'VariableNames', ...
    {'JobID', 'Machine', 'PlannedStart_h', 'OptimizedStart_h', 'Delay_h', 'Finish_h', 'Due_h'});

%% Return the schedule and battery dispatch for this delay
stateTime_h = [t_h; factory.horizon_h];
baseline_kW = startOptions.plannedFactory_kW;
result.maxDelay_h = maxDelay_h;
result.peakTarget_kW = peakTarget_kW;
result.batteryPower_kW = batteryPower_kW;
result.baselineCapacity_kWh = baselineCapacity_kWh;
result.capacity_kWh = capacity_kWh;
result.capacityAvoided_kWh = capacityAvoided_kWh;
result.dt_h = dt_h;
result.stateTime_h = stateTime_h;
result.baselineFactory_kW = baseline_kW;
result.factory_kW = factory_kW;
result.grid_kW = grid_kW;
result.charge_kW = charge_kW;
result.discharge_kW = discharge_kW;
result.energy_kWh = energy_kWh;
result.soc = soc;
result.factoryEnergy_kWh = factoryEnergy_kWh;
result.gridPeak_kW = max(grid_kW);
result.throughput_kWh = throughput_kWh;
result.wearRate_EUR_per_kWh = wearRate_EUR_per_kWh;
result.wearCost_EUR = wearCost_EUR;
result.schedule = schedule;
result.capacitySolverInfo = capacityInfo;
if ~writeReport
    return
end

%% Display and save the scenario report
fprintf('\nJoint production scheduling and battery sizing\n');
fprintf('Permitted delay per batch: %.2f h\n', maxDelay_h);
fprintf('Grid limit: %.2f kW | Battery power limit: %.2f kW\n', peakTarget_kW, batteryPower_kW);
if isnan(baselineCapacity_kWh)
    fprintf('Battery-only reference: infeasible at these power and grid limits\n');
else
    fprintf('Battery-only capacity: %.2f kWh\n', baselineCapacity_kWh);
    fprintf('Battery capacity avoided: %.2f kWh\n', capacityAvoided_kWh);
end
fprintf('Joint minimum battery capacity: %.2f kWh\n', capacity_kWh);
fprintf('Rescheduled factory peak before battery: %.2f kW\n', max(factory_kW));
fprintf('Grid peak with battery: %.2f kW\n', max(grid_kW));
fprintf('Daily battery throughput: %.2f kWh (AC charge + discharge)\n', throughput_kWh);
fprintf('Illustrative battery wear cost: EUR %.2f/day\n', wearCost_EUR);
fprintf('All %d batches preserved | Factory energy: %.2f kWh\n', height(jobs), factoryEnergy_kWh);
disp(schedule);

fig = figure('Color', 'w', 'Name', 'Joint scheduling and storage', ...
    'Position', [100 100 1050 740]);
subplot(2, 1, 1);
stairs(stateTime_h, [baseline_kW; baseline_kW(end)], ...
    'Color', [0.55 0.55 0.55], 'LineWidth', 1.5);
hold on;
stairs(stateTime_h, [factory_kW; factory_kW(end)], ...
    'Color', [0.00 0.45 0.74], 'LineWidth', 1.6);
stairs(stateTime_h, [grid_kW; grid_kW(end)], ...
    'Color', [0.00 0.45 0.20], 'LineWidth', 1.7);
yline(peakTarget_kW, '--r');
set(gca, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
xlim([0 factory.horizon_h]); grid on;
ylabel('Demand (kW)', 'Color', 'k');
title(sprintf('Up to %.2f h delay | Minimum battery %.2f kWh', ...
    maxDelay_h, capacity_kWh), 'Color', 'k');
legend({'Original factory', 'Rescheduled factory', 'Grid import', 'Grid limit'}, ...
    'Location', 'northeast', 'Color', 'w', 'TextColor', 'k');

subplot(2, 1, 2);
if capacity_kWh > tol
    plot(stateTime_h, 100 * soc, 'Color', [0.49 0.18 0.56], 'LineWidth', 1.7);
    hold on;
    yline(100 * socMin, '--r', 'Minimum');
    yline(100 * socMax, '--r', 'Maximum');
else
    text(factory.horizon_h / 2, 50, 'Scheduling alone meets the grid limit', ...
        'HorizontalAlignment', 'center', 'Color', 'k');
end
set(gca, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
xlim([0 factory.horizon_h]); ylim([0 100]); grid on;
xlabel('Time of day (hours)', 'Color', 'k');
ylabel('Battery SOC (%)', 'Color', 'k');

scenarioName = sprintf('step5_delay%g_target%g_P%g', ...
    maxDelay_h, peakTarget_kW, batteryPower_kW);
save(fullfile(resultsDir, [scenarioName '.mat']), 'result');
exportgraphics(fig, fullfile(resultsDir, [scenarioName '.png']), 'Resolution', 120);
end

function [solution, objective, solverInfo] = solveJointStage(problem, solverOptions, stage)
[solution, objective, flag, solverInfo] = solve(problem, ...
    'Solver', 'intlinprog', 'Options', solverOptions);
if double(flag) == -2
    error('Step5:Infeasible', 'No feasible solution for %s with these limits.', stage);
elseif double(flag) ~= 1
    error('Step5:SolveFailed', 'The %s solve ended with %s.', stage, char(string(flag)));
end
end
