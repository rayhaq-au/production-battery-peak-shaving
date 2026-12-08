function result = study02_rule_based_dispatch(batteryCapacity_kWh, batteryPower_kW)
% Simulate rule-based dispatch on the synthetic load profile.
% Inputs are nominal energy capacity (kWh) and AC power limit (kW).

%% Factory profile
if nargin < 1, batteryCapacity_kWh = 300; end
if nargin < 2, batteryPower_kW = 100; end
validateattributes(batteryCapacity_kWh, {'numeric'}, ...
    {'scalar', 'real', 'finite', 'positive'});
validateattributes(batteryPower_kW, {'numeric'}, ...
    {'scalar', 'real', 'finite', 'positive'});

projectDir = fileparts(mfilename('fullpath'));
resultsDir = fullfile(projectDir, 'results');
sourceFile = fullfile(resultsDir, 'step1_factory.mat');
assert(isfile(sourceFile), ...
    'Run study01_factory_load.m first to create results/step1_factory.mat.');
factory = load(sourceFile);
dt_h = factory.dt_h;
t_h = factory.t_h(:);
factory_kW = factory.factory_kW(:);
peakTarget_kW = factory.peakTarget_kW;
N = numel(t_h);
assert(numel(factory_kW) == N && all(isfinite(factory_kW)) && ...
    all(factory_kW >= 0), 'Factory demand must be finite and nonnegative.');

%% Battery parameters
battery.capacity_kWh = batteryCapacity_kWh;
battery.chargeMax_kW = batteryPower_kW;
battery.dischargeMax_kW = batteryPower_kW;
battery.etaCharge = 0.95;
battery.etaDischarge = 0.95;
battery.socMin = 0.10;
battery.socMax = 0.90;
battery.socInitial = 0.90;
assert(0 <= battery.socMin && battery.socMin < battery.socMax && ...
    battery.socMax <= 1 && battery.socInitial >= battery.socMin && ...
    battery.socInitial <= battery.socMax, 'Invalid SOC settings.');
assert(battery.etaCharge > 0 && battery.etaCharge <= 1 && ...
    battery.etaDischarge > 0 && battery.etaDischarge <= 1, ...
    'Each efficiency must be greater than zero and at most one.');

%% Dispatch and daily energy
dispatch = simulate_headroom_dispatch(factory_kW, dt_h, peakTarget_kW, battery);
charge_kW = dispatch.charge_kW;
discharge_kW = dispatch.discharge_kW;
grid_kW = dispatch.grid_kW;
energy_kWh = dispatch.energy_kWh;
soc = dispatch.soc;
factoryEnergy_kWh = sum(factory_kW) * dt_h;
gridEnergy_kWh = sum(grid_kW) * dt_h;
chargedAC_kWh = dispatch.chargedAC_kWh;
dischargedAC_kWh = dispatch.dischargedAC_kWh;
losses_kWh = dispatch.losses_kWh;
storedEnergyChange_kWh = dispatch.storedEnergyChange_kWh;

tol = 1e-6;
peakTargetMet = all(grid_kW <= peakTarget_kW + tol);
terminalSocRestored = abs(storedEnergyChange_kWh) < tol;
aboveTarget_h = sum(grid_kW > peakTarget_kW + tol) * dt_h;

fprintf('\nRule-based dispatch | %.2f kWh, %.0f kW power limit\n', ...
    battery.capacity_kWh, batteryPower_kW);
fprintf('Factory peak before battery: %.2f kW\n', max(factory_kW));
fprintf('Grid peak with battery: %.2f kW\n', max(grid_kW));
fprintf('Peak target: %.2f kW\n', peakTarget_kW);
fprintf('Time above target: %.2f hours\n', aboveTarget_h);
fprintf('Minimum SOC reached: %.2f %%\n', 100 * min(soc));
fprintf('Initial/final SOC: %.2f %% / %.2f %%\n', 100 * soc(1), 100 * soc(end));
fprintf('Factory electricity: %.2f kWh\n', factoryEnergy_kWh);
fprintf('Grid electricity: %.2f kWh\n', gridEnergy_kWh);
fprintf('Battery conversion losses: %.2f kWh\n', losses_kWh);
if peakTargetMet
    fprintf('Peak target met: YES\n');
else
    fprintf('Peak target met: NO - inspect battery energy and power limits.\n');
end
if terminalSocRestored
    fprintf('Terminal SOC restored: YES\n');
else
    fprintf(['Terminal SOC restored: NO - this run does not satisfy the ', ...
        'equal start/end SOC condition.\n']);
end

%% Plot demand, battery power, and stored energy fraction
stateTime_h = [t_h; factory.horizon_h];
fig = figure('Color', 'w', 'Name', 'Rule-based battery dispatch', ...
    'Position', [100 100 1000 850]);

subplot(3, 1, 1);
stairs(stateTime_h, [factory_kW; factory_kW(end)], ...
    'Color', [0.55 0.55 0.55], 'LineWidth', 1.3);
hold on;
stairs(stateTime_h, [grid_kW; grid_kW(end)], 'b', 'LineWidth', 1.6);
yline(peakTarget_kW, '--r', 'Grid peak target');
set(gca, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
xlim([0 factory.horizon_h]); grid on;
ylabel('Demand (kW)', 'Color', 'k');
title(sprintf('%.2f kWh / %.0f kW battery | Grid peak %.0f kW', ...
    battery.capacity_kWh, batteryPower_kW, max(grid_kW)), 'Color', 'k');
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
plot(stateTime_h, 100 * soc, 'Color', [0.49 0.18 0.56], 'LineWidth', 1.6);
hold on;
yline(100 * battery.socMin, '--r', 'Minimum');
yline(100 * battery.socMax, '--r', 'Maximum');
set(gca, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
xlim([0 factory.horizon_h]); ylim([0 100]); grid on;
xlabel('Time of day (hours)', 'Color', 'k');
ylabel('SOC (%)', 'Color', 'k');
title('Stored energy / nominal battery energy capacity', 'Color', 'k');

%% Return and save each scenario separately for later comparisons
result.sourceFile = sourceFile;
result.battery = battery;
result.dt_h = dt_h;
result.t_h = t_h;
result.stateTime_h = stateTime_h;
result.factory_kW = factory_kW;
result.grid_kW = grid_kW;
result.charge_kW = charge_kW;
result.discharge_kW = discharge_kW;
result.energy_kWh = energy_kWh;
result.soc = soc;
result.peakTarget_kW = peakTarget_kW;
result.factoryPeak_kW = max(factory_kW);
result.gridPeak_kW = max(grid_kW);
result.factoryEnergy_kWh = factoryEnergy_kWh;
result.gridEnergy_kWh = gridEnergy_kWh;
result.chargedAC_kWh = chargedAC_kWh;
result.dischargedAC_kWh = dischargedAC_kWh;
result.losses_kWh = losses_kWh;
result.storedEnergyChange_kWh = storedEnergyChange_kWh;
result.peakTargetMet = peakTargetMet;
result.terminalSocRestored = terminalSocRestored;
result.aboveTarget_h = aboveTarget_h;

scenarioName = sprintf('step2_E%g_P%g', battery.capacity_kWh, batteryPower_kW);
save(fullfile(resultsDir, [scenarioName '.mat']), 'result');
exportgraphics(fig, fullfile(resultsDir, [scenarioName '.png']), 'Resolution', 120);
end
