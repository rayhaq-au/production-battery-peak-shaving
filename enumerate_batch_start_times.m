function options = enumerate_batch_start_times(factory, maxDelay_h)
% Enumerate starts consistent with the maximum delay and batch deadlines.
jobs = factory.jobs;
dt_h = factory.dt_h;
N = numel(factory.t_h);
nJobs = height(jobs);
nMachines = numel(factory.machineNames);

durationSlots = round(jobs.Duration_h / dt_h);
plannedSlot = round(jobs.PlannedStart_h / dt_h) + 1;
latestStart_h = min([jobs.PlannedStart_h + maxDelay_h, ...
    jobs.Due_h - jobs.Duration_h, ...
    factory.horizon_h - jobs.Duration_h], [], 2);
lastAllowedSlot = floor(latestStart_h / dt_h + 1e-8) + 1;
nStarts = lastAllowedSlot - plannedSlot + 1;
assert(all(nStarts >= 1), ...
    'A batch has no feasible start time within its delay/deadline limits.');

nOptions = sum(nStarts);
options.job = zeros(nOptions, 1);
options.start_h = zeros(nOptions, 1);
options.choiceByJob = sparse(nJobs, nOptions);
options.powerByTime = sparse(N, nOptions);
options.machineOccupancy = sparse(nMachines * N, nOptions);
q = 0;
for j = 1:nJobs
    m = jobs.MachineID(j);
    for firstSlot = plannedSlot(j):lastAllowedSlot(j)
        q = q + 1;
        slots = firstSlot:(firstSlot + durationSlots(j) - 1);
        options.job(q) = j;
        options.start_h(q) = (firstSlot - 1) * dt_h;
        options.choiceByJob(j, q) = 1;
        options.powerByTime(slots, q) = jobs.Power_kW(j);
        options.machineOccupancy((m - 1) * N + slots, q) = 1;
    end
end
options.delay_h = options.start_h - jobs.PlannedStart_h(options.job);
options.planned = options.delay_h == 0;
options.plannedFactory_kW = factory.base_kW(:) + ...
    full(sum(options.powerByTime(:, options.planned), 2));
assert(all(sum(options.machineOccupancy(:, options.planned), 2) <= 1), ...
    'The original planned schedule overlaps jobs on the same machine.');
end
