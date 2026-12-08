function study = study07_measured_load_sizing(settings)
% Size storage for grid peak targets over the 2017 industrial load profile.
% Use NumDays to select a shorter window.
% CsvFile follows the Braeuer dataset schema, https://doi.org/10.5281/zenodo.3899018.
% DispatchPolicy="headroom" plots charging under the demand limit.

arguments
    settings.CsvFile (1,1) string = ""
    settings.Plant (1,1) string = "LG 30"
    settings.StartDate (1,1) datetime = datetime(2017,1,1)
    settings.NumDays (1,1) double {mustBeInteger, mustBePositive} = 365
    settings.BatteryPower_kW (1,1) double {mustBeNonnegative, mustBeFinite} = 40
    settings.DispatchPolicy (1,1) string ...
        {mustBeMember(settings.DispatchPolicy,["optimized","headroom"])} = "optimized"
    settings.PeakReduction_pct (1,:) double {mustBeNonempty, mustBeFinite, ...
        mustBeNonnegative, mustBeLessThanOrEqual(settings.PeakReduction_pct,100)} = [0 5 10 15 20 25]
end

%% Read one plant and verify a continuous measurement window
projectDir = fileparts(mfilename('fullpath'));
assert(exist('linprog', 'file') == 2, ...
    'Measured-load sizing requires Optimization Toolbox (linprog).');
fullYear = isempty(settings.StartDate.TimeZone) && ...
    settings.StartDate == datetime(2017,1,1) && settings.NumDays == 365;
if fullYear
    data = prepare_2017_load_profiles(settings.CsvFile, settings.Plant);
    load_kW = data.load_kW;
    intervalStart = data.intervalStart;
    endDate = datetime(2018,1,1);
    dt_h = data.dt_h;
    settings.CsvFile = data.csvFile;
    filledMask = data.missing;
    repeatedClockMask = data.repeated;
else
    [load_kW, intervalStart, endDate, dt_h, settings.CsvFile] = ...
        import_industrial_load_window(settings.CsvFile, settings.Plant, ...
        settings.StartDate, settings.NumDays);
    filledMask = false(size(load_kW));
    repeatedClockMask = false(size(load_kW));
end
stateTime = [intervalStart; endDate];
baselinePeak_kW = max(load_kW);
baselineEnergy_kWh = sum(load_kW) * dt_h;

%% Try grid limits relative to the measured peak
reduction_pct = unique(settings.PeakReduction_pct(:));
gridLimit_kW = baselinePeak_kW * (1 - reduction_pct / 100);
minimumDischargePower_kW = baselinePeak_kW - gridLimit_kW;
minimumCapacity_kWh = NaN(size(gridLimit_kW));
achievedPeak_kW = NaN(size(gridLimit_kW));
status = strings(size(gridLimit_kW));
cases = cell(size(gridLimit_kW));

for k = 1:numel(gridLimit_kW)
    try
        % [] lets MATLAB choose the start SOC. The final SOC must match it.
        % One continuous simulation carries stored energy across midnight.
        cases{k} = optimize_fixed_load_storage(load_kW, dt_h, gridLimit_kW(k), ...
            settings.BatteryPower_kW, []);
        minimumCapacity_kWh(k) = cases{k}.capacity_kWh;
        achievedPeak_kW(k) = cases{k}.gridPeak_kW;
        status(k) = "Feasible";
    catch err
        switch err.identifier
            case 'FixedLoad:InsufficientPower'
                status(k) = "Insufficient battery power";
            case 'FixedLoad:InsufficientRecharge'
                status(k) = "Insufficient recharge headroom";
            case 'FixedLoad:Infeasible'
                status(k) = "Infeasible under the model constraints";
            otherwise
                rethrow(err);
        end
    end
end
summary = table(reduction_pct, gridLimit_kW, minimumDischargePower_kW, ...
    minimumCapacity_kWh, achievedPeak_kW, status, 'VariableNames', ...
    {'PeakReduction_pct', 'GridLimit_kW', 'MinDischargePower_kW', ...
    'MinNominalCapacity_kWh', 'AchievedGridPeak_kW', 'Status'});
feasible = status == "Feasible";
assert(all(diff(minimumCapacity_kWh(feasible)) >= -1e-5), ...
    'Tightening the grid limit should preserve or increase the minimum capacity.');

fprintf('\nMeasured-load sizing | %s | %s to %s (end exclusive)\n', settings.Plant, ...
    string(settings.StartDate, 'yyyy-MM-dd'), string(endDate, 'yyyy-MM-dd'));
fprintf('Load profile: %d intervals | Peak %.2f kW | Mean %.2f kW | Energy %.2f kWh\n', ...
    numel(load_kW), baselinePeak_kW, mean(load_kW), baselineEnergy_kWh);
if fullYear
    fprintf('%d missing intervals filled using matched medians | %d repeated clock intervals retained\n', ...
        nnz(filledMask), nnz(repeatedClockMask));
end
fprintf('Battery charge and discharge power limit: %.2f kW\n', settings.BatteryPower_kW);
disp(summary);

%% Compare both dispatch policies for the tightest feasible peak target
chosen = find(feasible & minimumCapacity_kWh > 1e-5, 1, 'last');
dispatchComparison = table();
headroomDispatch = [];
selected = [];
policyLabel = 'Measured demand';
if ~isempty(chosen)
    optimized = cases{chosen};
    battery = optimized.battery;
    battery.capacity_kWh = optimized.capacity_kWh;
    % Match the optimizer's starting energy. The controller can end at a different SOC.
    battery.socInitial = min(battery.socMax, max(battery.socMin, optimized.soc(1)));
    peakTarget_kW = gridLimit_kW(chosen);
    headroomDispatch = simulate_headroom_dispatch(load_kW, dt_h, peakTarget_kW, battery);
    gridPeak_kW = [optimized.gridPeak_kW; headroomDispatch.gridPeak_kW];
    aboveTarget_h = dt_h * [nnz(optimized.grid_kW > peakTarget_kW + 1e-5); ...
        nnz(headroomDispatch.grid_kW > peakTarget_kW + 1e-5)];
    throughput_kWh = [optimized.throughput_kWh; headroomDispatch.throughput_kWh];
    losses_kWh = [optimized.losses_kWh; headroomDispatch.losses_kWh];
    initialSOC_pct = 100 * [optimized.soc(1); headroomDispatch.soc(1)];
    finalSOC_pct = 100 * [optimized.soc(end); headroomDispatch.soc(end)];
    dispatchComparison = table(["Optimized"; "Headroom"], repmat(peakTarget_kW,2,1), gridPeak_kW, ...
        aboveTarget_h, throughput_kWh, losses_kWh, initialSOC_pct, finalSOC_pct, 'VariableNames', ...
        {'Policy','GridTarget_kW','GridPeak_kW','TimeAboveTarget_h','Throughput_kWh', ...
        'ConversionLoss_kWh','InitialSOC_pct','FinalSOC_pct'});
    fprintf('\nDispatch comparison | %.2f kWh battery | %.0f%% target\n', ...
        battery.capacity_kWh, reduction_pct(chosen));
    disp(dispatchComparison);

    selected = optimized;
    policyLabel = 'Optimized dispatch';
    if settings.DispatchPolicy == "headroom"
        selected = headroomDispatch;
        policyLabel = 'Headroom control';
    end
end

%% Monthly peaks for billing comparisons
monthlyPeaks = table();
if fullYear
    baselineMonth_kW = accumarray(data.monthId, load_kW, [12 1], @max);
    optimizedMonth_kW = baselineMonth_kW;
    headroomMonth_kW = baselineMonth_kW;
    if ~isempty(chosen)
        optimizedMonth_kW = accumarray(data.monthId, optimized.grid_kW, [12 1], @max);
        headroomMonth_kW = accumarray(data.monthId, headroomDispatch.grid_kW, [12 1], @max);
    end
    monthlyPeaks = table(datetime(2017,(1:12)',1,'Format','yyyy-MM'), baselineMonth_kW, ...
        optimizedMonth_kW, headroomMonth_kW, 'VariableNames', ...
        {'Month','BaselinePeak_kW','OptimizedGridPeak_kW','HeadroomGridPeak_kW'});
end

%% Save the settings, scenario results, and report
study.settings = settings;
study.sourceDoi = "10.5281/zenodo.3899018";
study.intervalStart = intervalStart;
study.stateTime = stateTime;
study.dt_h = dt_h;
study.load_kW = load_kW;
study.filledMask = filledMask;
study.repeatedClockMask = repeatedClockMask;
study.baselinePeak_kW = baselinePeak_kW;
study.baselineEnergy_kWh = baselineEnergy_kWh;
study.summary = summary;
study.cases = cases;
study.dispatchComparison = dispatchComparison;
study.headroomDispatch = headroomDispatch;
study.monthlyPeaks = monthlyPeaks;
study.daily = table();
if fullYear
    [fig, study.daily] = plotFullYear(study, chosen, selected, policyLabel);
    chartSuffix = '_full_year.png';
else
    fig = plotPeakWindow(study, chosen, selected, policyLabel);
    chartSuffix = '.png';
end
resultsDir = fullfile(projectDir, 'results');
if ~isfolder(resultsDir), mkdir(resultsDir); end
stem = sprintf('step7_%s_%s_%dd_P%g', regexprep(settings.Plant, '[^a-zA-Z0-9]', ''), ...
    string(settings.StartDate, 'yyyyMMdd'), settings.NumDays, settings.BatteryPower_kW);
output = fullfile(resultsDir, stem);
writetable(summary, [output '.csv']);
if ~isempty(dispatchComparison)
    writetable(dispatchComparison, [output '_dispatch_comparison.csv']);
end
if fullYear
    writetable(monthlyPeaks, [output '_monthly_peaks.csv']);
end
if settings.DispatchPolicy == "headroom"
    output = [output '_headroom'];
end
save([output '.mat'], 'study');
exportgraphics(fig, [output chartSuffix], 'Resolution', 150);
fprintf('Saved measured-load results to %s\n', resultsDir);
end

function fig = plotPeakWindow(study, chosen, selected, policyLabel)
load_kW = study.load_kW;
stateTime = study.stateTime;
dt_h = study.dt_h;
fig = figure('Name', 'Measured load battery sizing', ...
    'Color', 'w', 'Position', [100 60 1050 980]);
layout = tiledlayout(fig, 4, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
ax1 = nexttile(layout);
plotCapacity(ax1, study);

% Show up to two days around the highest measured interval.
[~, peakIndex] = max(load_kW);
firstSlot = max(1, peakIndex - 96);
lastSlot = min(numel(load_kW), peakIndex + 95);
slots = firstSlot:lastSlot;
peakViewTime = stateTime(firstSlot:lastSlot+1);
peakTimeLabel = 'Recorded local time';
if any(diff(peakViewTime) <= seconds(0))
    peakViewTime = (0:numel(slots))' * dt_h;
    peakTimeLabel = 'Elapsed time in peak window (h)';
end
ax2 = nexttile(layout);
stairs(ax2, peakViewTime, [load_kW(slots); load_kW(lastSlot)], ...
    'Color', [0.45 0.45 0.45], 'LineWidth', 1.3, 'DisplayName', 'Measured demand');
hold(ax2, 'on');
ylabel(ax2, 'Demand (kW)', 'Color', 'k');
ax3 = nexttile(layout);
ax4 = nexttile(layout);

if isempty(chosen)
    title(ax2, 'Measured demand around the highest interval', 'Color', 'k');
    plot(ax3, peakViewTime([1 end]), [0 0], 'Color', [0.45 0.45 0.45]);
    ylim(ax3, [-1 1]);
    text(ax3, mean(peakViewTime([1 end])), 0.5, 'No battery dispatch to display', ...
        'HorizontalAlignment', 'center', 'Color', 'k');
    plot(ax4, peakViewTime([1 end]), [NaN NaN]);
else
    stairs(ax2, peakViewTime, [selected.grid_kW(slots); selected.grid_kW(lastSlot)], ...
        'Color', [0.00 0.45 0.27], 'LineWidth', 1.5, 'DisplayName', 'Grid with battery');
    optimized = study.cases{chosen};
    yline(ax2, study.summary.GridLimit_kW(chosen), '--r', 'DisplayName', 'Grid limit');
    title(ax2, sprintf('Peak window | %s | %.0f%% target | %.2f kWh battery', ...
        policyLabel, study.summary.PeakReduction_pct(chosen), optimized.capacity_kWh), 'Color', 'k');

    hold(ax3, 'on');
    % Positive power supplies the factory. Negative power charges the battery.
    plotSlots = [slots lastSlot];
    stairs(ax3, peakViewTime, selected.discharge_kW(plotSlots), ...
        'Color', [0.78 0.29 0.07], 'LineWidth', 1.6, 'DisplayName', 'Discharging (+)');
    stairs(ax3, peakViewTime, -selected.charge_kW(plotSlots), ...
        'Color', [0.00 0.42 0.70], 'LineWidth', 1.6, 'DisplayName', 'Charging (-)');
    yline(ax3, 0, ':', 'Color', [0.45 0.45 0.45], 'HandleVisibility', 'off');
    powerLimit_kW = 1.08 * max([1; selected.charge_kW(slots); selected.discharge_kW(slots)]);
    ylim(ax3, [-powerLimit_kW powerLimit_kW]);
    legend(ax3, 'Location', 'northeast', 'Orientation', 'horizontal', 'Color', 'w', 'TextColor', 'k');

    plot(ax4, peakViewTime, 100 * selected.soc(firstSlot:lastSlot+1), ...
        'Color', [0.47 0.24 0.61], 'LineWidth', 1.6, 'DisplayName', policyLabel);
    if study.settings.DispatchPolicy == "headroom"
        hold(ax4, 'on');
        plot(ax4, peakViewTime, 100 * optimized.soc(firstSlot:lastSlot+1), '--', ...
            'Color', [0.40 0.40 0.40], 'LineWidth', 1.3, 'DisplayName', 'Optimized dispatch');
        legend(ax4, 'Location', 'southeast', 'Color', 'w', 'TextColor', 'k');
    end
end
legend(ax2, 'Location', 'northeast', 'Color', 'w', 'TextColor', 'k');
ylabel(ax3, 'Battery power (kW)', 'Color', 'k');
ylabel(ax4, 'Battery SOC (%)', 'Color', 'k');
ylim(ax4, [0 100]);
xlabel(ax4, peakTimeLabel, 'Color', 'k');
linkaxes([ax2 ax3 ax4], 'x');
xlim(ax4, peakViewTime([1 end]));
xticklabels(ax2, {});
xticklabels(ax3, {});

for ax = [ax2 ax3 ax4]
    set(ax, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
    grid(ax, 'on');
    ax.Toolbar.Visible = 'off';
end
end

function plotCapacity(ax, study)
plot(ax, study.summary.PeakReduction_pct, study.summary.MinNominalCapacity_kWh, '-o', 'Color', [0.00 0.36 0.69], ...
    'MarkerFaceColor', [0.00 0.36 0.69], 'LineWidth', 1.7);
xticks(ax, study.summary.PeakReduction_pct);
xlabel(ax, 'Requested peak reduction (%)', 'Color', 'k');
ylabel(ax, 'Nominal capacity (kWh)', 'Color', 'k');
title(ax, sprintf('%s | %g kW battery power limit', study.settings.Plant, study.settings.BatteryPower_kW), 'Color', 'k');
set(ax, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
grid(ax, 'on');
ax.Toolbar.Visible = 'off';
end

function [fig, daily] = plotFullYear(study, chosen, dispatch, policyLabel)
[dayId, date] = findgroups(dateshift(study.intervalStart, 'start', 'day'));
daily = table(date, accumarray(dayId, study.load_kW, [], @max), ...
    accumarray(dayId, double(study.filledMask)), 'VariableNames', ...
    {'Day','BaselinePeak_kW','FilledIntervals'});
hasBattery = ~isempty(dispatch);
if hasBattery
    daily.GridPeak_kW = accumarray(dayId, dispatch.grid_kW, [], @max);
    daily.Charged_kWh = study.dt_h * accumarray(dayId, dispatch.charge_kW);
    daily.Discharged_kWh = study.dt_h * accumarray(dayId, dispatch.discharge_kW);
    % Include both SOC boundaries of each interval in its daily range.
    daily.MinimumSOC_pct = 100 * accumarray(dayId, min(dispatch.soc(1:end-1), dispatch.soc(2:end)), [], @min);
    daily.MaximumSOC_pct = 100 * accumarray(dayId, max(dispatch.soc(1:end-1), dispatch.soc(2:end)), [], @max);
end

fig = figure('Name', 'Full-year measured load and battery operation', ...
    'Color', 'w', 'Position', [100 60 1080 620+360*hasBattery]);
layout = tiledlayout(fig, 2 + 2*hasBattery, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
plotCapacity(nexttile(layout), study);
ax = nexttile(layout);
plot(ax(1), date, daily.BaselinePeak_kW, 'Color', [0.40 0.40 0.40], ...
    'DisplayName', 'Factory demand');
title(ax(1), sprintf('%s | Full-year 2017 | %s', study.settings.Plant, policyLabel), 'Color', 'k');
ylabel(ax(1), 'Daily peak (kW)', 'Color', 'k');
if hasBattery
    hold(ax(1), 'on');
    plot(ax(1), date, daily.GridPeak_kW, 'Color', [0.00 0.45 0.27], 'DisplayName', 'Grid with battery');
    yline(ax(1), study.summary.GridLimit_kW(chosen), '--r', 'DisplayName', 'Grid limit');
    legend(ax(1), 'Location', 'northeast', 'Orientation', 'horizontal', 'Color', 'w', 'TextColor', 'k');

    ax(2) = nexttile(layout);
    bar(ax(2), date, daily.Discharged_kWh, 1, 'FaceColor', [0.78 0.29 0.07], ...
        'EdgeColor', 'none', 'DisplayName', 'Discharging (+)');
    hold(ax(2), 'on');
    bar(ax(2), date, -daily.Charged_kWh, 1, 'FaceColor', [0.00 0.42 0.70], ...
        'EdgeColor', 'none', 'DisplayName', 'Charging (-)');
    ylabel(ax(2), 'Daily energy (kWh)', 'Color', 'k');
    legend(ax(2), 'Location', 'northeast', 'Orientation', 'horizontal', 'Color', 'w', 'TextColor', 'k');

    ax(3) = nexttile(layout);
    plot(ax(3), date, daily.MinimumSOC_pct, 'Color', [0.47 0.24 0.61], 'DisplayName', 'Daily minimum');
    hold(ax(3), 'on');
    plot(ax(3), date, daily.MaximumSOC_pct, 'Color', [0.20 0.38 0.57], 'DisplayName', 'Daily maximum');
    ylim(ax(3), [0 100]);
    ylabel(ax(3), 'Battery SOC (%)', 'Color', 'k');
    legend(ax(3), 'Location', 'southoutside', 'Orientation', 'horizontal', 'Color', 'w', 'TextColor', 'k');
    linkaxes(ax, 'x');
    xticklabels(ax(1), {});
    xticklabels(ax(2), {});
end
xlim(ax(end), [date(1) date(end)+days(1)]);
xtickformat(ax(end), 'MMM');
monthTicks = datetime(2017,1:12,1);
for panel = ax
    xticks(panel, monthTicks);
    set(panel, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
    grid(panel, 'on');
    panel.Toolbar.Visible = 'off';
end
end
