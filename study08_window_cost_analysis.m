function economics = study08_window_cost_analysis(settings)
% Estimate annual storage economics from a repeating measured load window.
% The window peak represents the annual peak, and only energy losses scale with duration.

arguments
    settings.CsvFile (1,1) string = ""
    settings.Plant (1,1) string = "LG 30"
    settings.StartDate (1,1) datetime = datetime(2017,1,1)
    settings.NumDays (1,1) double {mustBeInteger, mustBePositive} = 30
    settings.MaxBatteryPower_kW (1,1) double {mustBeNonnegative, mustBeFinite} = 40
    settings.RateCount (1,1) double {mustBeInteger, mustBeGreaterThanOrEqual(settings.RateCount,2)} = 5
    settings.EnergyRate_EUR_per_kWh (1,1) double {mustBePositive, mustBeFinite} = 0.20
    settings.EnergyCapex_EUR_per_kWh (1,1) double {mustBePositive, mustBeFinite} = 300
    settings.PowerCapex_EUR_per_kW (1,1) double {mustBePositive, mustBeFinite} = 300
    settings.FixedInstallation_EUR (1,1) double {mustBeNonnegative, mustBeFinite} = 1500
    settings.AnnualOMFraction (1,1) double {mustBeNonnegative, mustBeFinite} = 0.015
    settings.ProjectLife_years (1,1) double {mustBePositive, mustBeInteger} = 10
    settings.DiscountRate (1,1) double {mustBeNonnegative, mustBeFinite} = 0.06
end

%% Load window and annual costs
assert(exist('linprog', 'file') == 2, ...
    'Window cost analysis requires Optimization Toolbox.');
[load_kW, intervalStart, endDate, dt_h, settings.CsvFile] = ...
    import_industrial_load_window(settings.CsvFile, settings.Plant, ...
    settings.StartDate, settings.NumDays);
baselinePeak_kW = max(load_kW);
startYear = year(settings.StartDate);
daysInYear = days(datetime(startYear+1,1,1) - datetime(startYear,1,1));
windowsPerYear = daysInYear / settings.NumDays;
i = settings.DiscountRate;
n = settings.ProjectLife_years;
if i == 0
    capitalRecoveryFactor = 1 / n;
else
    capitalRecoveryFactor = i / (1 - (1 + i)^(-n));
end

%% Fixed targets and cost optimum
tariffs = german_2017_demand_rates(settings.RateCount);
rates = tariffs.DemandCharge_EUR_per_kW_year;
baseRate = rates(end);
best = solveCostCase(load_kW, dt_h, baselinePeak_kW, ...
    baseRate, settings, windowsPerYear, capitalRecoveryFactor, false);
targets_pct = [0; 5; 10; 15; 20; 25];
gridLimits_kW = baselinePeak_kW * (1 - targets_pct / 100);
rowTemplate = best;
summary = repmat(rowTemplate, numel(targets_pct), 1);
summary(1) = noBatteryCase(baselinePeak_kW);
for k = 2:numel(targets_pct)
    outcome = solveCostCase(load_kW, dt_h, gridLimits_kW(k), ...
        baseRate, settings, windowsPerYear, capitalRecoveryFactor, true);
    summary(k) = outcome;
end
comparison = [table(targets_pct, 'VariableNames', {'TargetReduction_pct'}), ...
    struct2table(summary, 'AsArray', true)];
feasible = comparison.Status == "Feasible";
assert(all(best.AnnualNetSavings_EUR >= comparison.AnnualNetSavings_EUR(feasible) - 1e-4), ...
    'The free cost optimum should perform at least as well as a forced target.');

%% Annual demand-rate sensitivity
sensitivityRows = repmat(rowTemplate, numel(rates), 1);
for k = 1:numel(rates)
    if rates(k) == baseRate
        outcome = best;
    else
        outcome = solveCostCase(load_kW, dt_h, baselinePeak_kW, ...
            rates(k), settings, windowsPerYear, capitalRecoveryFactor, false);
    end
    sensitivityRows(k) = outcome;
end
sensitivity = [tariffs, struct2table(sensitivityRows, 'AsArray', true)];

fprintf('\n%s | Measured %s to %s (end exclusive)\n', settings.Plant, ...
    string(settings.StartDate, 'yyyy-MM-dd'), string(endDate, 'yyyy-MM-dd'));
fprintf('Window peak used as the annual peak. Annual losses scaled by %.2f windows.\n', windowsPerYear);
fprintf('Demand charge: EUR %.2f/kW-year | Energy: EUR %.3f/kWh\n', ...
    baseRate, settings.EnergyRate_EUR_per_kWh);
fprintf('Best peak reduction: %.2f%% (%.2f to %.2f kW)\n', ...
    best.PeakReduction_pct, baselinePeak_kW, best.GridPeak_kW);
fprintf('Optimal battery: %.2f kW and %.2f nominal kWh | Investment: EUR %.2f\n', ...
    best.BatteryPower_kW, best.BatteryCapacity_kWh, best.Investment_EUR);
fprintf('Annual demand charge savings: EUR %.2f\n', best.AnnualDemandSaving_EUR);
fprintf('Annual cost of conversion losses: EUR %.2f\n', best.AnnualLossCost_EUR);
fprintf('Annualized equipment and operating cost: EUR %.2f\n', best.AnnualEquipmentAndOM_EUR);
fprintf('Net annual-equivalent savings: EUR %.2f\n', best.AnnualNetSavings_EUR);
disp(comparison);
disp(sensitivity(:, {'DemandCharge_EUR_per_kW_year', 'PeakReduction_pct', 'AnnualNetSavings_EUR'}));

%% Figures
fig = figure('Name', 'Measured-window economics', 'Color', 'w', 'Position', [100 100 1040 680]);
layout = tiledlayout(fig, 2, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
ax1 = nexttile(layout);
hold(ax1, 'on');
yline(ax1, 0, ':', 'Color', [0.45 0.45 0.45], 'HandleVisibility', 'off');
plot(ax1, targets_pct, comparison.AnnualNetSavings_EUR, '-o', 'Color', [0.00 0.36 0.69], ...
    'MarkerFaceColor', [0.00 0.36 0.69], 'LineWidth', 1.7);
scatter(ax1, best.PeakReduction_pct, best.AnnualNetSavings_EUR, 70, ...
    [0.00 0.48 0.30], 'diamond', 'filled');
xticks(ax1, targets_pct);
xlim(ax1, [-0.75, max([targets_pct; best.PeakReduction_pct]) + 0.75]);
xlabel(ax1, 'Requested peak reduction (%)', 'Color', 'k');
ylabel(ax1, 'Net savings (EUR/year)', 'Color', 'k');
title(ax1, sprintf('%s | EUR %g/kW-year | Cost optimum %.2f%%', ...
    settings.Plant, baseRate, best.PeakReduction_pct), 'Color', 'k');
legend(ax1, {'Feasible target cases', 'Cost optimum'}, 'Location', 'best', 'TextColor', 'k', 'Color', 'w');

ax2 = nexttile(layout);
plot(ax2, rates, sensitivity.PeakReduction_pct, '-s', ...
    'Color', [0.45 0.24 0.60], 'MarkerFaceColor', [0.45 0.24 0.60], 'LineWidth', 1.7);
xlabel(ax2, 'Annual demand charge (EUR/kW-year)', 'Color', 'k');
ylabel(ax2, 'Optimal peak reduction (%)', 'Color', 'k');
title(ax2, 'Reoptimized at each demand charge', 'Color', 'k');
for ax = [ax1 ax2]
    set(ax, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
    grid(ax, 'on');
    ax.Toolbar.Visible = 'off';
end

%% Outputs
economics.settings = settings;
economics.sourceDoi = "10.5281/zenodo.3899018";
economics.intervalStart = intervalStart;
economics.load_kW = load_kW;
economics.dt_h = dt_h;
economics.baselinePeak_kW = baselinePeak_kW;
economics.windowsPerYear = windowsPerYear;
economics.capitalRecoveryFactor = capitalRecoveryFactor;
economics.best = best;
economics.comparison = comparison;
economics.sensitivity = sensitivity;

resultsDir = fullfile(fileparts(mfilename('fullpath')), 'results');
if ~isfolder(resultsDir), mkdir(resultsDir); end
stem = sprintf('window_tariffs_%s_%s_%dd_P%g', regexprep(settings.Plant, '[^a-zA-Z0-9]', ''), ...
    string(settings.StartDate, 'yyyyMMdd'), settings.NumDays, settings.MaxBatteryPower_kW);
output = fullfile(resultsDir, stem);
writetable(comparison, [output '_targets.csv']);
writetable(sensitivity, [output '_tariffs.csv']);
save([output '.mat'], 'economics');
exportgraphics(fig, [output '.png'], 'Resolution', 150);
end

function outcome = solveCostCase(load_kW, dt_h, maxGridPeak_kW, rate, settings, windowsPerYear, crf, fixedTarget)
% Solve the variable-size problem first, then compare the build option
% (including its fixed installation cost) to the zero-battery alternative.
baselinePeak_kW = max(load_kW);
N = numel(load_kW);
tol = 1e-5;
outcome = struct('PeakReduction_pct', NaN, 'GridPeak_kW', NaN, ...
    'BatteryPower_kW', NaN, 'BatteryCapacity_kWh', NaN, 'Investment_EUR', NaN, ...
    'AnnualDemandSaving_EUR', NaN, 'AnnualLossCost_EUR', NaN, ...
    'AnnualEquipmentAndOM_EUR', NaN, 'AnnualNetSavings_EUR', NaN, 'Status', "Infeasible");
if baselinePeak_kW - maxGridPeak_kW > settings.MaxBatteryPower_kW + tol
    outcome.Status = "Insufficient battery power";
    return
end

etaCharge = 0.95;
etaDischarge = 0.95;
socMin = 0.10;
socMax = 0.90;
power = optimvar('power_kW', 'LowerBound', 0, 'UpperBound', settings.MaxBatteryPower_kW);
capacity = optimvar('capacity_kWh', 'LowerBound', 0);
peak = optimvar('peak_kW', 'LowerBound', 0, 'UpperBound', maxGridPeak_kW);
charge = optimvar('charge_kW', N, 1, 'LowerBound', 0);
discharge = optimvar('discharge_kW', N, 1, 'LowerBound', 0, 'UpperBound', load_kW);
stored = optimvar('stored_kWh', N + 1, 1, 'LowerBound', 0);
grid = load_kW + charge - discharge;

problem = optimproblem;
if fixedTarget
    problem.Constraints.fixedPeak = peak == maxGridPeak_kW;
end
problem.Constraints.chargePower = charge <= power;
problem.Constraints.dischargePower = discharge <= power;
problem.Constraints.gridPeak = grid <= peak;
problem.Constraints.minSOC = stored >= socMin * capacity;
problem.Constraints.maxSOC = stored <= socMax * capacity;
problem.Constraints.energyBalance = stored(2:end) == stored(1:end-1) + ...
    (etaCharge * charge - discharge / etaDischarge) * dt_h;
problem.Constraints.cyclicSOC = stored(end) == stored(1);

annualization = crf + settings.AnnualOMFraction;
variableCapex = settings.EnergyCapex_EUR_per_kWh * capacity + settings.PowerCapex_EUR_per_kW * power;
% The omitted baseline energy and baseline demand charges are constants.
% At a positive flat energy rate simultaneous charge/discharge would waste
% energy. Reducing both can preserve SOC and lower grid import and cost.
problem.Objective = annualization * variableCapex + rate * (peak - baselinePeak_kW) + ...
    windowsPerYear * settings.EnergyRate_EUR_per_kWh * sum(charge - discharge) * dt_h;
solverOptions = optimoptions('linprog', 'Display', 'none');
[sol, objective, flag] = solve(problem, 'Solver', 'linprog', 'Options', solverOptions);
if double(flag) == -2
    return
elseif double(flag) ~= 1
    error('WindowCostAnalysis:SolverFailed', 'Economic optimization stopped with %s.', string(flag));
end

grid_kW = load_kW + sol.charge_kW - sol.discharge_kW;
assert(all(grid_kW >= -tol & grid_kW <= maxGridPeak_kW + tol), 'Grid limit check failed.');
assert(all(sol.charge_kW <= sol.power_kW + tol & sol.discharge_kW <= sol.power_kW + tol), ...
    'Battery power check failed.');
assert(~any(sol.charge_kW > tol & sol.discharge_kW > tol), 'Simultaneous battery operation detected.');
assert(all(sol.stored_kWh >= socMin * sol.capacity_kWh - tol & ...
    sol.stored_kWh <= socMax * sol.capacity_kWh + tol) && ...
    abs(sol.stored_kWh(end) - sol.stored_kWh(1)) < tol, 'SOC check failed.');
loss_kWh = sum(sol.charge_kW - sol.discharge_kW) * dt_h;
conversionLoss_kWh = sum((1 - etaCharge) * sol.charge_kW + ...
    (1 / etaDischarge - 1) * sol.discharge_kW) * dt_h;
assert(abs(loss_kWh - conversionLoss_kWh) < tol, 'Energy loss accounting failed.');

outcome.Status = "Feasible";
outcome.GridPeak_kW = max(grid_kW);
outcome.PeakReduction_pct = 100 * (baselinePeak_kW - outcome.GridPeak_kW) / max(baselinePeak_kW, eps);
outcome.BatteryPower_kW = max(0, sol.power_kW);
outcome.BatteryCapacity_kWh = max(0, sol.capacity_kWh);
outcome.Investment_EUR = settings.EnergyCapex_EUR_per_kWh * outcome.BatteryCapacity_kWh + ...
    settings.PowerCapex_EUR_per_kW * outcome.BatteryPower_kW;
outcome.AnnualDemandSaving_EUR = rate * (baselinePeak_kW - outcome.GridPeak_kW);
outcome.AnnualLossCost_EUR = windowsPerYear * settings.EnergyRate_EUR_per_kWh * loss_kWh;
assert(abs(annualization * outcome.Investment_EUR + outcome.AnnualLossCost_EUR - ...
    outcome.AnnualDemandSaving_EUR - objective) < 1e-4 || rate == 0, ...
    'Annual cost breakdown does not reconcile to the solver objective.');
if outcome.BatteryPower_kW > tol
    outcome.Investment_EUR = outcome.Investment_EUR + settings.FixedInstallation_EUR;
end
outcome.AnnualEquipmentAndOM_EUR = annualization * outcome.Investment_EUR;
outcome.AnnualNetSavings_EUR = outcome.AnnualDemandSaving_EUR - ...
    outcome.AnnualLossCost_EUR - outcome.AnnualEquipmentAndOM_EUR;

if maxGridPeak_kW >= baselinePeak_kW - tol && outcome.AnnualNetSavings_EUR <= tol
    % A zero-battery case is available when the original peak is allowed.
    outcome = noBatteryCase(baselinePeak_kW);
end
end

function outcome = noBatteryCase(baselinePeak_kW)
outcome = struct('PeakReduction_pct', 0, 'GridPeak_kW', baselinePeak_kW, ...
    'BatteryPower_kW', 0, 'BatteryCapacity_kWh', 0, 'Investment_EUR', 0, ...
    'AnnualDemandSaving_EUR', 0, 'AnnualLossCost_EUR', 0, ...
    'AnnualEquipmentAndOM_EUR', 0, 'AnnualNetSavings_EUR', 0, 'Status', "Feasible");
end
