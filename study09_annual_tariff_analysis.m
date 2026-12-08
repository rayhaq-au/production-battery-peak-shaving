function annual = study09_annual_tariff_analysis(settings)
% Size storage for one 2017 plant under a range of annual demand charges.
%   annual = study09_annual_tariff_analysis(Plant="LG 21");

arguments
    settings.CsvFile (1,1) string = ""
    settings.Plant (1,1) string = "LG 30"
    settings.RateCount (1,1) double {mustBeInteger, mustBeGreaterThanOrEqual(settings.RateCount,2)} = 5
    settings.MaxBatteryPower_kW (1,1) double {mustBeFinite, mustBeNonnegative} = 40
    settings.EnergyRate_EUR_per_kWh (1,1) double {mustBeFinite, mustBePositive} = 0.20
    settings.EnergyCapex_EUR_per_kWh (1,1) double {mustBeFinite, mustBePositive} = 300
    settings.PowerCapex_EUR_per_kW (1,1) double {mustBeFinite, mustBePositive} = 300
    settings.FixedInstallation_EUR (1,1) double {mustBeFinite, mustBeNonnegative} = 1500
    settings.AnnualOMFraction (1,1) double {mustBeFinite, mustBeNonnegative} = 0.015
    settings.ProjectLife_years (1,1) double {mustBePositive, mustBeInteger} = 10
    settings.DiscountRate (1,1) double {mustBeFinite, mustBeNonnegative} = 0.06
end

assert(exist('linprog', 'file') == 2, 'Annual tariff analysis requires Optimization Toolbox.');
data = prepare_2017_load_profiles(settings.CsvFile, settings.Plant);
settings.CsvFile = data.csvFile;
load_kW = data.load_kW;
dt_h = data.dt_h;
basePeak_kW = max(load_kW);
baselineEnergy_kWh = sum(load_kW) * dt_h;
fullLoadHours = baselineEnergy_kWh / basePeak_kW;
fprintf('\n%s | Annual tariff analysis | %.0f full-load hours\n', settings.Plant, fullLoadHours);
if fullLoadHours < 2500
    fprintf('The profile is below the 2,500-hour tariff band at baseline. Rates are sensitivity scenarios.\n');
end

n = settings.ProjectLife_years;
i = settings.DiscountRate;
capitalRecoveryFactor = 1/n;
if i > 0
    capitalRecoveryFactor = i/(1 - (1+i)^(-n));
end
annualization = capitalRecoveryFactor + settings.AnnualOMFraction;
rates = german_2017_demand_rates(settings.RateCount);

%% Storage needed at fixed peak limits
targets_pct = [0; 5; 10; 15; 20; 25];
gridLimit_kW = basePeak_kW * (1 - targets_pct/100);
minCapacity_kWh = NaN(size(targets_pct));
status = strings(size(targets_pct));
for k = 1:numel(targets_pct)
    [minCapacity_kWh(k), status(k)] = minimum_capacity_for_peak_limit( ...
        load_kW, dt_h, gridLimit_kW(k), settings.MaxBatteryPower_kW);
end
technical = table(targets_pct, gridLimit_kW, basePeak_kW-gridLimit_kW, minCapacity_kWh, status, ...
    'VariableNames', {'TargetReduction_pct','AnnualGridLimit_kW','MinDischargePower_kW', ...
    'MinNominalCapacity_kWh','Status'});

%% Optimize one annual billed peak per tariff
for k = 1:height(rates)
    rate = rates.DemandCharge_EUR_per_kW_year(k);
    outcomes(k,1) = optimize_annual_battery_cost(load_kW, dt_h, settings, annualization, rate); %#ok<AGROW>
end
economics = struct2table(outcomes, 'AsArray', true);
sensitivity = [rates, removevars(economics, 'DemandCharge_EUR_per_kW_year')];
assert(all(diff(sensitivity.AnnualNetSavings_EUR) >= -1e-4), ...
    'Optimal savings should be nondecreasing with the annual demand rate.');

baseRate = rates.DemandCharge_EUR_per_kW_year(end);
model = build_annual_dispatch_model(load_kW, dt_h, settings.MaxBatteryPower_kW);
[best, dispatch] = optimize_annual_battery_dispatch(model, settings, annualization, baseRate);
assert(abs(best.AnnualNetSavings_EUR - outcomes(end).AnnualNetSavings_EUR) < 1e-4, ...
    'Interval dispatch and storage sizing disagree at the Westnetz rate.');

% Report monthly peaks as operational statistics. The billed peak is annual.
monthly = table(datetime(2017,(1:12)',1,'Format','MMM'), ...
    accumarray(data.monthId, load_kW, [12 1], @max), ...
    accumarray(data.monthId, dispatch.grid_kW, [12 1], @max), ...
    accumarray(data.monthId, double(data.missing), [12 1]), 'VariableNames', ...
    {'Month','BaselinePeak_kW','GridPeakWithBattery_kW','FilledIntervals'});

endpoints = [1 height(rates)];
for k = 1:numel(endpoints)
    rate = rates.DemandCharge_EUR_per_kW_year(endpoints(k));
    stress(k,1) = optimize_annual_battery_cost(data.stress_kW, dt_h, settings, annualization, rate); %#ok<AGROW>
end
gap = rates(endpoints,:);
gap.AnnualNetSavings_EUR = sensitivity.AnnualNetSavings_EUR(endpoints);
gap.HighLoadGapNetSavings_EUR = [stress.AnnualNetSavings_EUR]';

disp(sensitivity(:, {'TariffCase','DemandCharge_EUR_per_kW_year','AnnualPeakReduction_pct', ...
    'BatteryPower_kW','BatteryCapacity_kWh','AnnualNetSavings_EUR'}));

%% Figures and outputs
fig = figure('Name', 'Annual tariff analysis', 'Color', 'w', 'Position', [100 100 1050 820]);
layout = tiledlayout(fig, 3, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
ax1 = nexttile(layout);
bars = bar(ax1, 1:12, [monthly.BaselinePeak_kW, monthly.GridPeakWithBattery_kW], 'grouped');
bars(1).FaceColor = [0.50 0.55 0.62];
bars(2).FaceColor = [0.00 0.45 0.29];
xticks(ax1, 1:12); xticklabels(ax1, string(monthly.Month, 'MMM'));
ylabel(ax1, 'Observed peak (kW)', 'Color', 'k');
title(ax1, sprintf('%s | Monthly peaks under the Westnetz annual tariff', settings.Plant), 'Color', 'k');
legend(ax1, {'Baseline','Grid with optimized battery'}, 'Location', 'northeastoutside', ...
    'TextColor', 'k', 'Color', 'w');

ax2 = nexttile(layout);
plot(ax2, targets_pct, minCapacity_kWh, '-o', 'Color', [0.00 0.36 0.69], ...
    'MarkerFaceColor', [0.00 0.36 0.69], 'LineWidth', 1.7);
xticks(ax2, targets_pct);
xlabel(ax2, 'Target reduction in annual grid peak (%)', 'Color', 'k');
ylabel(ax2, 'Minimum nominal capacity (kWh)', 'Color', 'k');

ax3 = nexttile(layout);
plot(ax3, rates.DemandCharge_EUR_per_kW_year, sensitivity.AnnualNetSavings_EUR, '-s', ...
    'Color', [0.44 0.22 0.61], 'MarkerFaceColor', [0.44 0.22 0.61], 'LineWidth', 1.7);
xlabel(ax3, 'Annual demand charge (EUR/kW-year)', 'Color', 'k');
ylabel(ax3, 'Net savings (EUR/year)', 'Color', 'k');
title(ax3, 'Berlin to Westnetz demand-rate sensitivity', 'Color', 'k');
for ax = [ax1 ax2 ax3]
    set(ax, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
    grid(ax, 'on');
    ax.Toolbar.Visible = 'off';
end

annual = struct('settings',settings, 'sourceDoi',"10.5281/zenodo.3899018", 'dt_h',dt_h, ...
    'rawTime',data.rawTime, 'raw_kW',data.raw_kW, 'load_kW',load_kW, ...
    'filledMask',data.missing, 'repeatedClockMask',data.repeated, 'stressLoad_kW',data.stress_kW, ...
    'modeledEnergy_kWh',baselineEnergy_kWh, 'fullLoadHours',fullLoadHours, ...
    'capitalRecoveryFactor',capitalRecoveryFactor, 'best',best, 'dispatch',dispatch, ...
    'technical',technical, 'monthly',monthly, 'sensitivity',sensitivity, 'gapComparison',gap);
resultsDir = fullfile(fileparts(mfilename('fullpath')), 'results');
if ~isfolder(resultsDir), mkdir(resultsDir); end
plantLabel = regexprep(settings.Plant, '[^a-zA-Z0-9]', '');
output = fullfile(resultsDir, sprintf('annual_tariffs_%s_2017_P%g', plantLabel, settings.MaxBatteryPower_kW));
writetable(technical, [output '_targets.csv']);
writetable(monthly, [output '_monthly_peaks.csv']);
writetable(sensitivity, [output '_rates.csv']);
writetable(gap, [output '_gap.csv']);
save([output '.mat'], 'annual');
exportgraphics(fig, [output '.png'], 'Resolution', 150);
end
