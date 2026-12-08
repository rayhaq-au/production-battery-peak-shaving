function result = study03_fixed_schedule_sizing(peakTarget_kW, batteryPower_kW)
% Minimize storage capacity for a fixed synthetic production schedule.
% The peak target and battery power limit are in kW.

%% Load the factory profile and choose the grid target and power limit
projectDir = fileparts(mfilename('fullpath'));
resultsDir = fullfile(projectDir, 'results');
sourceFile = fullfile(resultsDir, 'step1_factory.mat');
assert(isfile(sourceFile), 'Run study01_factory_load.m first.');
assert(exist('linprog', 'file') == 2, ...
    'Fixed-schedule sizing requires Optimization Toolbox (linprog).');
factory = load(sourceFile);
if nargin < 1, peakTarget_kW = factory.peakTarget_kW; end
if nargin < 2, batteryPower_kW = 100; end
validateattributes(peakTarget_kW, {'numeric'}, ...
    {'scalar', 'real', 'finite', 'nonnegative'});
validateattributes(batteryPower_kW, {'numeric'}, ...
    {'scalar', 'real', 'finite', 'nonnegative'});

dt_h = factory.dt_h;
t_h = factory.t_h(:);
factory_kW = factory.factory_kW(:);
N = numel(t_h);
assert(numel(factory_kW) == N && all(isfinite(factory_kW)) && ...
    all(factory_kW >= 0), 'Factory demand must be finite and nonnegative.');

%% Solve the shared battery model at 90% starting and ending SOC
try
    result = optimize_fixed_load_storage(factory_kW, dt_h, peakTarget_kW, batteryPower_kW, 0.90);
catch err
    if startsWith(err.identifier, 'FixedLoad:')
        if strcmp(err.identifier, 'FixedLoad:InsufficientPower')
            error('Step3:InsufficientPower', '%s', err.message);
        elseif strcmp(err.identifier, 'FixedLoad:DispatchSolveFailed')
            error('Step3:DispatchSolveFailed', '%s', err.message);
        end
        error('Step3:CapacitySolveFailed', '%s', err.message);
    end
    rethrow(err);
end

battery = result.battery;
capacity_kWh = result.capacity_kWh;
charge_kW = result.charge_kW;
discharge_kW = result.discharge_kW;
grid_kW = result.grid_kW;
soc = result.soc;
tol = 1e-5;

fprintf('\nMinimum battery capacity with a fixed production schedule\n');
fprintf('Factory peak: %.2f kW\n', max(factory_kW));
fprintf('Grid peak target: %.2f kW\n', peakTarget_kW);
fprintf('Battery power limit: %.2f kW\n', batteryPower_kW);
fprintf('Minimum nominal battery capacity: %.2f kWh\n', capacity_kWh);
fprintf('Usable stored energy (SOC window): %.2f kWh\n', ...
    (battery.socMax - battery.socMin) * capacity_kWh);
fprintf('Optimized grid peak: %.2f kW\n', max(grid_kW));
if capacity_kWh > tol
    fprintf('Minimum SOC reached: %.2f %%\n', 100 * min(soc));
    fprintf('Initial/final SOC: %.2f %% / %.2f %%\n', 100 * soc(1), 100 * soc(end));
else
    fprintf('No battery is required for this grid target.\n');
end
fprintf('Largest above-target episode: %.2f kWh (AC)\n', result.largestEpisodeAC_kWh);
fprintf('Energy-based capacity lower bound: %.2f kWh\n', result.capacityLowerBound_kWh);
fprintf('Factory electricity: %.2f kWh\n', result.factoryEnergy_kWh);
fprintf('Grid electricity: %.2f kWh\n', result.gridEnergy_kWh);
fprintf('Battery conversion losses: %.2f kWh\n', result.losses_kWh);
fprintf('Solver status: OPTIMAL\n');
fprintf('Physical and energy balance checks: PASSED\n');

%% Plot the optimized dispatch (charging times need not be unique)
stateTime_h = [t_h; factory.horizon_h];
fig = figure('Color', 'w', 'Name', 'Fixed-schedule battery sizing', ...
    'Position', [100 100 1000 850]);
subplot(3, 1, 1);
stairs(stateTime_h, [factory_kW; factory_kW(end)], ...
    'Color', [0.55 0.55 0.55], 'LineWidth', 1.3);
hold on;
stairs(stateTime_h, [grid_kW; grid_kW(end)], 'b', 'LineWidth', 1.6);
yline(peakTarget_kW, '--r');
set(gca, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
xlim([0 factory.horizon_h]); grid on;
ylabel('Demand (kW)', 'Color', 'k');
title(sprintf('Minimum capacity %.2f kWh | Power limit %.0f kW', ...
    capacity_kWh, batteryPower_kW), 'Color', 'k');
legend({'Factory', 'Grid', 'Target'}, 'Location', 'northeast', ...
    'TextColor', 'k', 'Color', 'w');

subplot(3, 1, 2);
netDischarge_kW = discharge_kW - charge_kW;
stairs(stateTime_h, [netDischarge_kW; netDischarge_kW(end)], ...
    'Color', [0.00 0.45 0.20], 'LineWidth', 1.5);
hold on; yline(0, ':k');
set(gca, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
xlim([0 factory.horizon_h]); grid on;
ylabel('Battery power (kW)', 'Color', 'k');
title('Positive: discharging | Negative: charging', 'Color', 'k');

subplot(3, 1, 3);
if capacity_kWh > tol
    plot(stateTime_h, 100 * soc, 'Color', [0.49 0.18 0.56], 'LineWidth', 1.6);
    hold on;
    yline(100 * battery.socMin, '--r', 'Minimum');
    yline(100 * battery.socMax, '--r', 'Maximum');
else
    text(factory.horizon_h / 2, 50, 'No battery required', ...
        'HorizontalAlignment', 'center', 'Color', 'k');
end
set(gca, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
xlim([0 factory.horizon_h]); ylim([0 100]); grid on;
xlabel('Time of day (hours)', 'Color', 'k');
ylabel('SOC (%)', 'Color', 'k');
title('Stored energy / nominal battery energy capacity', 'Color', 'k');

%% Save the battery-only reference for the later scheduling comparison
result.sourceFile = sourceFile;
result.jobs = factory.jobs;
result.start_h = factory.start_h;
result.t_h = t_h;
result.stateTime_h = stateTime_h;

scenarioName = sprintf('step3_target%g_P%g', peakTarget_kW, batteryPower_kW);
save(fullfile(resultsDir, [scenarioName '.mat']), 'result');
exportgraphics(fig, fullfile(resultsDir, [scenarioName '.png']), 'Resolution', 120);
end
