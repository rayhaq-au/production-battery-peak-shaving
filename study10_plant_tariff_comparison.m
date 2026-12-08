function comparison = study10_plant_tariff_comparison(settings)
% Compare all 2017 profiles under the same annual demand-rate scenarios.

arguments
    settings.CsvFile (1,1) string = ""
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

assert(exist('linprog', 'file') == 2, 'The plant comparison requires Optimization Toolbox.');
plants = compose("LG %02d", (1:30)');
data = prepare_2017_load_profiles(settings.CsvFile, plants);
settings.CsvFile = data.csvFile;
rates = german_2017_demand_rates(settings.RateCount);
dt_h = data.dt_h;
n = settings.ProjectLife_years;
i = settings.DiscountRate;
annualization = 1/n + settings.AnnualOMFraction;
if i > 0
    annualization = i/(1 - (1+i)^(-n)) + settings.AnnualOMFraction;
end

annualPeak_kW = max(data.load_kW, [], 1)';
annualEnergy_kWh = dt_h * sum(data.load_kW, 1)';
fullLoadHours = annualEnergy_kWh ./ annualPeak_kW;
hoursNearPeak = dt_h * sum(data.load_kW >= 0.9*annualPeak_kW', 1)';
fitsTariffBand = fullLoadHours >= 2500;
duplicateOf = strings(size(plants));
minCapacity20_kWh = NaN(size(plants));
targetStatus = strings(size(plants));

%% Cost and capacity across all load profiles
for p = 1:numel(plants)
    load_kW = data.load_kW(:,p);
    [minCapacity20_kWh(p), targetStatus(p)] = minimum_capacity_for_peak_limit( ...
        load_kW, dt_h, 0.8*annualPeak_kW(p), settings.MaxBatteryPower_kW);
    sameProfile = arrayfun(@(k) isequaln(data.raw_kW(:,k), data.raw_kW(:,p)), 1:p-1);
    match = find(sameProfile, 1);
    if ~isempty(match)
        duplicateOf(p) = plants(match);
        outcomes(p,:) = outcomes(match,:); %#ok<AGROW>
        continue
    end
    for k = 1:height(rates)
        outcomes(p,k) = optimize_annual_battery_cost(load_kW, dt_h, settings, annualization, ...
            rates.DemandCharge_EUR_per_kW_year(k)); %#ok<AGROW>
    end
end

profiles = table(plants, duplicateOf, annualPeak_kW, annualEnergy_kWh, fullLoadHours, fitsTariffBand, ...
    hoursNearPeak, minCapacity20_kWh, targetStatus, 'VariableNames', ...
    {'Plant','DuplicateOf','BaselineAnnualPeak_kW','BaselineAnnualEnergy_kWh','FullLoadHours', ...
    'Fits2500HourBand','HoursAtOrAbove90pctAnnualPeak','MinCapacityFor20pctCut_kWh','Target20pctStatus'});
rateByRow = rates(repelem((1:height(rates))', height(profiles)), :);
costs = removevars(struct2table(outcomes(:), 'AsArray', true), 'DemandCharge_EUR_per_kW_year');
cases = [repmat(profiles, height(rates), 1), rateByRow, costs];
cases.BaselineDemandCharge_EUR = cases.BaselineAnnualPeak_kW .* cases.DemandCharge_EUR_per_kW_year;
cases.BilledDemandWithBattery_EUR = cases.AnnualGridPeak_kW .* cases.DemandCharge_EUR_per_kW_year;

ranking = profiles;
ranking.BerlinNetSavings_EUR = [outcomes(:,1).AnnualNetSavings_EUR]';
ranking.WestnetzNetSavings_EUR = [outcomes(:,end).AnnualNetSavings_EUR]';
ranking.WestnetzPeakReduction_pct = [outcomes(:,end).AnnualPeakReduction_pct]';
ranking.WestnetzBatteryPower_kW = [outcomes(:,end).BatteryPower_kW]';
ranking.WestnetzBatteryCapacity_kWh = [outcomes(:,end).BatteryCapacity_kWh]';
assert(all(ranking.WestnetzNetSavings_EUR >= ranking.BerlinNetSavings_EUR - 1e-4), ...
    'Optimal savings should be nondecreasing with the annual demand rate.');
ranking = sortrows(ranking, {'Fits2500HourBand','WestnetzNetSavings_EUR','Plant'}, ...
    {'descend','descend','ascend'});
eligible = find(ranking.Fits2500HourBand & ranking.DuplicateOf == "");
ranking.WestnetzRank = NaN(height(ranking),1);
ranking.WestnetzRank(eligible) = (1:numel(eligible))';

%% Fill the missing December intervals with the observed monthly peak
stressRows = unique([eligible(1:min(3,numel(eligible))); find(ismember(ranking.Plant, ["LG 21","LG 30"]))], ...
    'stable');
ranking.BerlinHighLoadGapNetSavings_EUR = NaN(height(ranking),1);
ranking.WestnetzHighLoadGapNetSavings_EUR = NaN(height(ranking),1);
for p = stressRows'
    plantIndex = find(plants == ranking.Plant(p), 1);
    stressLoad_kW = data.stress_kW(:,plantIndex);
    low = optimize_annual_battery_cost(stressLoad_kW, dt_h, settings, annualization, ...
        rates.DemandCharge_EUR_per_kW_year(1));
    high = optimize_annual_battery_cost(stressLoad_kW, dt_h, settings, annualization, ...
        rates.DemandCharge_EUR_per_kW_year(end));
    ranking.BerlinHighLoadGapNetSavings_EUR(p) = low.AnnualNetSavings_EUR;
    ranking.WestnetzHighLoadGapNetSavings_EUR(p) = high.AnnualNetSavings_EUR;
end
fprintf('\n%d profiles, %d distinct, %d distinct above the 2,500-hour threshold.\n', ...
    height(profiles), nnz(profiles.DuplicateOf == ""), numel(eligible));
disp(ranking(eligible(1:min(10,numel(eligible))), {'WestnetzRank','Plant','FullLoadHours', ...
    'BerlinNetSavings_EUR','WestnetzNetSavings_EUR','WestnetzPeakReduction_pct', ...
    'WestnetzBatteryPower_kW','WestnetzBatteryCapacity_kWh'}));

%% Figures and outputs
profitable = eligible(ranking.WestnetzNetSavings_EUR(eligible) > 0);
selected = unique([profitable(1:min(6,numel(profitable))); find(ismember(ranking.Plant, ["LG 21","LG 30"]))], ...
    'stable');
shortlist = ranking(selected,:);
fig = figure('Name', '2017 plant tariff comparison', 'Color', 'w', 'Position', [100 100 1040 520]);
layout = tiledlayout(fig, 1, 2, 'TileSpacing', 'compact', 'Padding', 'compact');
ax1 = nexttile(layout);
hold(ax1, 'on');
colororder(ax1, [0.00 0.36 0.69; 0.00 0.48 0.30; 0.55 0.25 0.70; 0.82 0.37 0.06; ...
    0.45 0.33 0.23; 0.68 0.21 0.35]);
for p = 1:height(shortlist)
    scenarios = cases(cases.Plant == shortlist.Plant(p), :);
    plot(ax1, scenarios.DemandCharge_EUR_per_kW_year, scenarios.AnnualNetSavings_EUR, ...
        '-o', 'LineWidth', 1.7, 'DisplayName', shortlist.Plant(p));
end
title(ax1, 'Savings across the annual tariff range', 'Color', 'k');
xlabel(ax1, 'Annual demand charge (EUR/kW-year)', 'Color', 'k');
ylabel(ax1, 'Net annual savings (EUR/year)', 'Color', 'k');
legend(ax1, 'Location', 'northwest', 'TextColor', 'k', 'Color', 'w');

ax2 = nexttile(layout);
barh(ax2, 1:height(shortlist), shortlist.MinCapacityFor20pctCut_kWh, 'FaceColor', [0.00 0.36 0.69]);
title(ax2, 'Minimum capacity for a 20% peak cut', 'Color', 'k');
xlabel(ax2, 'Nominal battery capacity (kWh)', 'Color', 'k');
for ax = [ax1 ax2]
    set(ax, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
    grid(ax, 'on');
    ax.Toolbar.Visible = 'off';
end
set(ax2, 'YDir', 'reverse');
yticks(ax2, 1:height(shortlist)); yticklabels(ax2, shortlist.Plant);
ylim(ax2, [0.45 height(shortlist)+0.55]);

comparison = struct('settings',settings, 'sourceDoi',"10.5281/zenodo.3899018", ...
    'rates',rates, 'cases',cases, 'ranking',ranking, 'shortlist',shortlist);
resultsDir = fullfile(fileparts(mfilename('fullpath')), 'results');
if ~isfolder(resultsDir), mkdir(resultsDir); end
prefix = fullfile(resultsDir, sprintf('plant_tariffs_2017_P%g', settings.MaxBatteryPower_kW));
writetable(ranking, [prefix '_ranking.csv']);
writetable(cases, [prefix '_cases.csv']);
save([prefix '.mat'], 'comparison');
exportgraphics(fig, [prefix '.png'], 'Resolution', 150);
end
