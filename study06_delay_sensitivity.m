function summary = study06_delay_sensitivity(delayMinutes)
% Quantify the storage capacity avoided at each permitted production delay.
% Supply delays in minutes. The default tests 0 to 120 minutes in 15-minute increments.

%% Set the experiment inputs once
defaultDelays_min = (0:15:120)';
if nargin < 1
    delayMinutes = defaultDelays_min;
end
validateattributes(delayMinutes, {'numeric'}, ...
    {'vector', 'nonempty', 'real', 'finite', 'nonnegative'});
maxDelay_min = unique(double(delayMinutes(:)));
projectDir = fileparts(mfilename('fullpath'));
resultsDir = fullfile(projectDir, 'results');
sourceFile = fullfile(resultsDir, 'step1_factory.mat');
assert(isfile(sourceFile), 'Run study01_factory_load.m first.');
factory = load(sourceFile, 'peakTarget_kW', 'dt_h');
peakTarget_kW = factory.peakTarget_kW;
batteryPower_kW = 100;
timeStep_min = factory.dt_h * 60;
assert(all(abs(maxDelay_min / timeStep_min - round(maxDelay_min / timeStep_min)) < 1e-8), ...
    'Use a multiple of the factory time step (%g minutes) for each delay.', timeStep_min);

%% Repeat the two optimizations at every permitted delay
nCases = numel(maxDelay_min);
scheduleCases = cell(nCases, 1);
jointCases = cell(nCases, 1);
scheduleOnlyPeak_kW = zeros(nCases, 1);
jointGridPeak_kW = zeros(nCases, 1);
jointCapacity_kWh = zeros(nCases, 1);
batteryOnlyCapacity_kWh = zeros(nCases, 1);
wearCost_EUR_per_day = zeros(nCases, 1);
fprintf('\nDelay sensitivity | Grid limit %.2f kW | Battery power limit %.2f kW\n', ...
    peakTarget_kW, batteryPower_kW);

for k = 1:nCases
    delay_h = maxDelay_min(k) / 60;
    fprintf('Case %d of %d (%g min delay)\n', k, nCases, maxDelay_min(k));
    % The final false suppresses individual figures and reports.
    scheduleCases{k} = study04_production_peak_optimization(delay_h, false);
    jointCases{k} = study05_joint_schedule_storage(delay_h, peakTarget_kW, batteryPower_kW, false);

    scheduleOnlyPeak_kW(k) = scheduleCases{k}.peak_kW;
    jointGridPeak_kW(k) = jointCases{k}.gridPeak_kW;
    jointCapacity_kWh(k) = jointCases{k}.capacity_kWh;
    batteryOnlyCapacity_kWh(k) = jointCases{k}.baselineCapacity_kWh;
    wearCost_EUR_per_day(k) = jointCases{k}.wearCost_EUR;
end

%% Calculate capacity avoided and check the comparison
tol = 1e-5;
assert(all(isfinite(batteryOnlyCapacity_kWh)), ...
    'Capacity avoided requires a feasible battery-only reference.');
baselineCapacity_kWh = batteryOnlyCapacity_kWh(1);
assert(all(abs(batteryOnlyCapacity_kWh - baselineCapacity_kWh) < tol), ...
    'All delay cases must have the same battery-only reference.');
assert(all(jointGridPeak_kW <= peakTarget_kW + tol) && ...
    all(jointCapacity_kWh <= baselineCapacity_kWh + tol), ...
    'A joint solution violates the grid limit or exceeds the reference capacity.');
assert(all(diff(jointCapacity_kWh) <= tol) && all(diff(scheduleOnlyPeak_kW) <= tol), ...
    'Allowing more delays should preserve or improve both optima.');
zeroBattery = jointCapacity_kWh <= tol;
scheduleMeetsLimit = scheduleOnlyPeak_kW <= peakTarget_kW + tol;
assert(all(zeroBattery == scheduleMeetsLimit), ...
    'The battery-free cases should match the feasible scheduling-only cases.');

capacityAvoided_kWh = max(0, baselineCapacity_kWh - jointCapacity_kWh);
capacityAvoided_pct = NaN(nCases, 1);
if baselineCapacity_kWh > tol
    capacityAvoided_pct = 100 * capacityAvoided_kWh / baselineCapacity_kWh;
end
summary = table(maxDelay_min, batteryOnlyCapacity_kWh, jointCapacity_kWh, ...
    capacityAvoided_kWh, capacityAvoided_pct, scheduleOnlyPeak_kW, ...
    jointGridPeak_kW, wearCost_EUR_per_day, 'VariableNames', ...
    {'MaxDelay_min', 'BatteryOnlyCapacity_kWh', 'JointCapacity_kWh', ...
     'CapacityAvoided_kWh', 'CapacityAvoided_pct', 'ScheduleOnlyPeak_kW', ...
     'JointGridPeak_kW', 'WearCost_EUR_per_day'});

fprintf('\nBattery-only reference: %.2f kWh\n', baselineCapacity_kWh);
disp(summary(:, {'MaxDelay_min', 'JointCapacity_kWh', 'CapacityAvoided_kWh', ...
    'CapacityAvoided_pct', 'ScheduleOnlyPeak_kW', 'JointGridPeak_kW'}));
firstZero = find(zeroBattery, 1);
if ~isempty(firstZero)
    fprintf('First tested delay that meets the grid limit without storage: %g min\n', ...
        maxDelay_min(firstZero));
end

%% Plot the capacity comparison and the scheduling-only grid peak
fig = figure('Color', 'w', 'Name', 'Production delay sensitivity', ...
    'Position', [100 100 1040 790]);
tiles = tiledlayout(fig, 2, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
% A new start slot becomes legal only at the next time-step boundary.
% For a gapped sample, show just the tested points.
if nCases > 1 && all(abs(diff(maxDelay_min) - timeStep_min) < 1e-8)
    draw = @stairs;
    lineStyle = '-';
else
    draw = @plot;
    lineStyle = 'none';
end
ax1 = nexttile(tiles);
hold(ax1, 'on');
yline(ax1, baselineCapacity_kWh, ':', 'Color', [0.35 0.35 0.35], 'LineWidth', 1.5);
draw(ax1, maxDelay_min, jointCapacity_kWh, 'LineStyle', lineStyle, ...
    'Marker', 'o', 'Color', [0.00 0.33 0.67], ...
    'MarkerFaceColor', [0.00 0.33 0.67], 'LineWidth', 2);
draw(ax1, maxDelay_min, capacityAvoided_kWh, 'LineStyle', lineStyle, ...
    'Marker', 's', 'Color', [0.00 0.48 0.30], ...
    'MarkerFaceColor', [0.00 0.48 0.30], 'LineWidth', 2);
title(ax1, sprintf('Battery sizing at a %g kW grid limit', peakTarget_kW), 'Color', 'k');
ylabel(ax1, 'Nominal battery capacity (kWh)', 'Color', 'k');
legend(ax1, {'Battery-only reference', 'Capacity required', 'Capacity avoided'}, ...
    'Location', 'northeastoutside', 'Color', 'w', 'TextColor', 'k');
ylim(ax1, [0 max(1, 1.12 * baselineCapacity_kWh)]);

ax2 = nexttile(tiles);
hold(ax2, 'on');
draw(ax2, maxDelay_min, scheduleOnlyPeak_kW, 'LineStyle', lineStyle, ...
    'Marker', 'd', 'Color', [0.49 0.20 0.61], ...
    'MarkerFaceColor', [0.49 0.20 0.61], 'LineWidth', 2);
yline(ax2, peakTarget_kW, '--', 'Color', [0.72 0.20 0.14], 'LineWidth', 1.5);
title(ax2, 'Minimum peak from scheduling alone', 'Color', 'k');
ylabel(ax2, 'Factory peak (kW)', 'Color', 'k');
xlabel(ax2, 'Maximum allowed start delay per batch (minutes)', 'Color', 'k');
legend(ax2, {'Scheduling only', 'Grid limit'}, ...
    'Location', 'northeastoutside', 'Color', 'w', 'TextColor', 'k');
peakRange_kW = [min([scheduleOnlyPeak_kW; peakTarget_kW]), ...
    max([scheduleOnlyPeak_kW; peakTarget_kW])];
peakPadding_kW = max(5, 0.07 * diff(peakRange_kW));
ylim(ax2, [max(0, peakRange_kW(1) - peakPadding_kW), peakRange_kW(2) + peakPadding_kW]);

for ax = [ax1 ax2]
    set(ax, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
    xlim(ax, [maxDelay_min(1)-timeStep_min/3, maxDelay_min(end)+timeStep_min/3]);
    if nCases <= 12
        xticks(ax, maxDelay_min);
    end
    grid(ax, 'on');
end

%% Export the table, chart, and individual scenario results
fileStem = 'study06_delay_sensitivity';
if ~isequal(maxDelay_min, defaultDelays_min)
    fileStem = 'step6_delay_sweep_custom';
end
output = fullfile(resultsDir, fileStem);
writetable(summary, [output '.csv']);
exportgraphics(fig, [output '.png'], 'Resolution', 150);
save([output '.mat'], 'summary', 'scheduleCases', 'jointCases', ...
    'sourceFile', 'peakTarget_kW', 'batteryPower_kW', 'timeStep_min');
fprintf('Saved sweep data and figure to %s\n', resultsDir);
end
