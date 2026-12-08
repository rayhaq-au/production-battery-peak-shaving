%% Synthetic factory load profile
clear; clc; close all;

%% Define the time grid and background demand
dt_h = 0.25;                       % 15 minutes expressed in hours
horizon_h = 24;
N = round(horizon_h / dt_h);
t_h = (0:N-1)' * dt_h;            % Interval STARTS: 0, 0.25, ..., 23.75
base_kW = 50 * ones(N, 1);         % Lights, ventilation, auxiliary loads
peakTarget_kW = 250;

%% Define eight independent batches on four dedicated machines
% Batches are nonpreemptive and have constant power and no precedence constraints.
machineNames = {'Press', 'Oven', 'Mixer', 'CNC'};
machineID = [1; 2; 3; 4; 1; 2; 3; 4];
power_kW = [80; 120; 60; 40; 80; 120; 60; 40];
duration_h = [2; 3; 1.5; 2.5; 2; 3; 1.5; 2.5];
plannedStart_h = [8; 8; 8; 8; 14; 14; 14; 14];
due_h = [12; 13; 11.5; 12.5; 18; 19; 17.5; 18.5];
jobs = table((1:8)', machineID, power_kW, duration_h, ...
    plannedStart_h, due_h, 'VariableNames', ...
    {'JobID', 'MachineID', 'Power_kW', 'Duration_h', ...
     'PlannedStart_h', 'Due_h'});

start_h = jobs.PlannedStart_h;

%% Check timing, deadlines, and machine availability; build demand
nMachines = numel(machineNames);
machine_kW = zeros(N, nMachines);
occupied = false(N, nMachines);

for j = 1:height(jobs)
    finish_h = start_h(j) + jobs.Duration_h(j);
    times_h = [start_h(j), jobs.Duration_h(j), jobs.Due_h(j)];
    assert(all(abs(times_h / dt_h - round(times_h / dt_h)) < 1e-9), ...
        'Start times, durations, and deadlines must align with the time grid.');
    assert(jobs.Duration_h(j) > 0 && start_h(j) >= jobs.PlannedStart_h(j), ...
        'Each batch needs positive duration and cannot start before its plan.');
    assert(finish_h <= horizon_h && finish_h <= jobs.Due_h(j), ...
        'A batch finishes outside the horizon or misses its deadline.');

    firstSlot = round(start_h(j) / dt_h) + 1;
    nSlots = round(jobs.Duration_h(j) / dt_h);
    slots = firstSlot:(firstSlot + nSlots - 1);
    m = jobs.MachineID(j);
    assert(~any(occupied(slots, m)), ...
        'Two batches overlap on the same machine.');
    occupied(slots, m) = true;
    machine_kW(slots, m) = jobs.Power_kW(j);
end

factory_kW = base_kW + sum(machine_kW, 2);

%% Calculate and independently check the main quantities
peak_kW = max(factory_kW);
energy_kWh = sum(factory_kW) * dt_h;
average_kW = energy_kWh / horizon_h;
expectedEnergy_kWh = sum(base_kW) * dt_h + ...
    sum(jobs.Power_kW .* jobs.Duration_h);
assert(abs(energy_kWh - expectedEnergy_kWh) < 1e-8, ...
    'Energy accounting failed: check the time indexing.');

fprintf('Time intervals: %d\n', N);
fprintf('Completed batches: %d\n', height(jobs));
fprintf('Factory peak: %.2f kW\n', peak_kW);
fprintf('Daily electricity: %.2f kWh\n', energy_kWh);
fprintf('Average demand: %.2f kW\n', average_kW);
disp(jobs);

%% Plot interval demand, including the final interval up to hour 24
edges_h = [t_h; horizon_h];
figure('Color', 'w', 'Name', 'Synthetic factory demand');
subplot(2, 1, 1);
stairs(edges_h, [machine_kW; machine_kW(end, :)], 'LineWidth', 1.4);
colororder([0 0.447 0.741; 0.850 0.325 0.098; ...
    0.466 0.674 0.188; 0.494 0.184 0.556]);
set(gca, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
xlim([0 horizon_h]); grid on;
ylabel('Machine demand (kW)', 'Color', 'k');
title('Two batches per machine', 'Color', 'k');
legend(machineNames, 'Location', 'northeast', ...
    'TextColor', 'k', 'Color', 'w');

subplot(2, 1, 2);
stairs(edges_h, [factory_kW; factory_kW(end)], 'b', 'LineWidth', 1.6);
set(gca, 'Color', 'w', 'XColor', 'k', 'YColor', 'k');
hold on;
yline(peakTarget_kW, '--r', 'Grid demand target');
xlim([0 horizon_h]); grid on;
xlabel('Time of day (hours)', 'Color', 'k');
ylabel('Factory demand (kW)', 'Color', 'k');
title(sprintf('Peak %.0f kW | Energy %.0f kWh', peak_kW, energy_kWh), ...
    'Color', 'k');

%% Export the baseline profile
projectDir = fileparts(mfilename('fullpath'));
resultsDir = fullfile(projectDir, 'results');
if ~exist(resultsDir, 'dir'), mkdir(resultsDir); end
save(fullfile(resultsDir, 'step1_factory.mat'), ...
    'dt_h', 'horizon_h', 't_h', 'jobs', 'start_h', 'machineNames', ...
    'base_kW', 'machine_kW', 'factory_kW', 'peakTarget_kW', ...
    'peak_kW', 'energy_kWh', 'average_kW');
