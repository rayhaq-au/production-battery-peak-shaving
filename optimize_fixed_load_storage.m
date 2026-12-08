function result = optimize_fixed_load_storage(factory_kW, dt_h, peakTarget_kW, batteryPower_kW, initialSOC)
% Minimize nominal storage for a fixed demand profile and grid peak limit.
% Use [] for a free initial SOC. The final SOC equals the initial SOC.

validateattributes(factory_kW, {'numeric'}, {'real', 'finite', 'nonnegative', 'vector', 'nonempty'});
validateattributes(dt_h, {'numeric'}, {'real', 'finite', 'positive', 'scalar'});
validateattributes(peakTarget_kW, {'numeric'}, {'real', 'finite', 'nonnegative', 'scalar'});
validateattributes(batteryPower_kW, {'numeric'}, {'real', 'finite', 'nonnegative', 'scalar'});
factory_kW = factory_kW(:);
N = numel(factory_kW);

%% Set the physical battery assumptions
battery.chargeMax_kW = batteryPower_kW;
battery.dischargeMax_kW = batteryPower_kW;
battery.etaCharge = 0.95;
battery.etaDischarge = 0.95;
battery.socMin = 0.10;
battery.socMax = 0.90;
battery.socInitial = initialSOC;
tol = 1e-5;
requiredDischarge_kW = max(factory_kW - peakTarget_kW, 0);
if max(requiredDischarge_kW) > batteryPower_kW + 1e-8
    error('FixedLoad:InsufficientPower', ...
        ['The target requires at least %.2f kW of discharge power, ', ...
         'but the limit is %.2f kW. Increasing energy capacity alone ', ...
         'cannot satisfy this target.'], ...
        max(requiredDischarge_kW), batteryPower_kW);
end

%% Define unknown quantities that MATLAB will choose
capacity = optimvar('capacity_kWh', 1, 1, 'LowerBound', 0);

% Below the target, available headroom limits charging. Above the target,
% chargeUpper is zero. At/below the target, dischargeUpper is zero.
chargeUpper_kW = min(batteryPower_kW, max(peakTarget_kW - factory_kW, 0));
dischargeUpper_kW = batteryPower_kW * double(factory_kW > peakTarget_kW);
% Over a cycle the battery must replenish all withdrawn stored energy.
maxRechargeStored_kWh = sum(chargeUpper_kW) * battery.etaCharge * dt_h;
requiredStored_kWh = sum(requiredDischarge_kW) * dt_h / battery.etaDischarge;
if maxRechargeStored_kWh + tol < requiredStored_kWh
    error('FixedLoad:InsufficientRecharge', ...
        'Available charging headroom cannot restore the starting SOC.');
end
charge = optimvar('charge_kW', N, 1, 'LowerBound', 0, ...
    'UpperBound', chargeUpper_kW);
discharge = optimvar('discharge_kW', N, 1, 'LowerBound', 0, ...
    'UpperBound', dischargeUpper_kW);
energy = optimvar('energy_kWh', N + 1, 1, 'LowerBound', 0);
gridDemand = factory_kW + charge - discharge;

%% Set the objective and physical constraints
problem = optimproblem('ObjectiveSense', 'minimize');
problem.Objective = capacity;              % The research quantity: kWh
problem.Constraints.gridUpper = gridDemand <= peakTarget_kW;
problem.Constraints.noExport = gridDemand >= 0;
problem.Constraints.socLower = energy >= battery.socMin * capacity;
problem.Constraints.socUpper = energy <= battery.socMax * capacity;
problem.Constraints.energyBalance = energy(2:end) == energy(1:end-1) + ...
    battery.etaCharge * charge * dt_h - ...
    discharge * dt_h / battery.etaDischarge;
if ~isempty(initialSOC)
    problem.Constraints.initialSOC = energy(1) == initialSOC * capacity;
end
problem.Constraints.finalSOC = energy(end) == energy(1);

%% Solve for minimum energy capacity using a linear programming solver
options = optimoptions('linprog', 'Display', 'none');
[solution, minimumCapacity_kWh, capacityExitflag, capacitySolverInfo] = ...
    solve(problem, 'Solver', 'linprog', 'Options', options);
if double(capacityExitflag) == -2
    error('FixedLoad:Infeasible', ...
        'The grid limit cannot be met with these power and SOC conditions.');
elseif double(capacityExitflag) ~= 1
    error('FixedLoad:CapacitySolveFailed', ...
        'Capacity optimization did not reach an optimum: %s', ...
        char(string(capacityExitflag)));
end

% A capacity-only objective may allow unnecessary discharge. Keep the
% optimal capacity fixed and minimize total AC throughput next.
problem.Constraints.fixedCapacity = capacity == minimumCapacity_kWh;
problem.Objective = sum(charge + discharge) * dt_h;
[solution, throughput_kWh, dispatchExitflag, dispatchSolverInfo] = ...
    solve(problem, 'Solver', 'linprog', 'Options', options);
if double(dispatchExitflag) ~= 1
    error('FixedLoad:DispatchSolveFailed', ...
        'Dispatch optimization did not reach an optimum: %s', ...
        char(string(dispatchExitflag)));
end

capacity_kWh = max(0, solution.capacity_kWh); % Normalize numerical -0
charge_kW = solution.charge_kW;
discharge_kW = solution.discharge_kW;
energy_kWh = solution.energy_kWh;
grid_kW = factory_kW + charge_kW - discharge_kW;
battery.capacity_kWh = capacity_kWh;
if capacity_kWh > tol
    soc = energy_kWh / capacity_kWh;
else
    soc = NaN(N + 1, 1);          % SOC is undefined if no battery is needed
end

%% Verify physical feasibility and an independent sizing lower bound
assert(abs(capacity_kWh - minimumCapacity_kWh) < tol, ...
    'The dispatch step changed the minimum capacity.');
assert(all(charge_kW >= -tol & charge_kW <= batteryPower_kW + tol) && ...
    all(discharge_kW >= -tol & discharge_kW <= batteryPower_kW + tol), ...
    'A battery power limit was violated.');
assert(~any(charge_kW > tol & discharge_kW > tol), ...
    'Simultaneous charging and discharging is not allowed.');
assert(all(grid_kW >= -tol & grid_kW <= peakTarget_kW + tol), ...
    'A grid import limit was violated.');
assert(all(energy_kWh >= battery.socMin * capacity_kWh - tol) && ...
    all(energy_kWh <= battery.socMax * capacity_kWh + tol), ...
    'An SOC limit was violated.');
if ~isempty(initialSOC)
    assert(abs(energy_kWh(1) - initialSOC * capacity_kWh) < tol, ...
        'The starting energy condition was violated.');
end
assert(abs(energy_kWh(end) - energy_kWh(1)) < tol, ...
    'The ending energy condition was violated.');
assert(max(abs(diff(energy_kWh) - battery.etaCharge * charge_kW * dt_h + ...
    discharge_kW * dt_h / battery.etaDischarge)) < tol, ...
    'An interval energy balance was violated.');

factoryEnergy_kWh = sum(factory_kW) * dt_h;
gridEnergy_kWh = sum(grid_kW) * dt_h;
chargedAC_kWh = sum(charge_kW) * dt_h;
dischargedAC_kWh = sum(discharge_kW) * dt_h;
losses_kWh = (1 - battery.etaCharge) * chargedAC_kWh + ...
    (1 / battery.etaDischarge - 1) * dischargedAC_kWh;
assert(abs(gridEnergy_kWh - factoryEnergy_kWh - losses_kWh - ...
    (energy_kWh(end) - energy_kWh(1))) < tol, ...
    'Energy accounting failed over the study period.');

% Every uninterrupted above-target episode must be supplied without
% recharging during that episode. This gives a necessary energy bound.
% If recharge opportunities between episodes are scarce, the LP minimum
% can be larger than this bound.
changes = diff([false; factory_kW > peakTarget_kW; false]);
episodeStarts = find(changes == 1);
episodeEnds = find(changes == -1) - 1;
episodeEnergy_kWh = zeros(numel(episodeStarts), 1);
for j = 1:numel(episodeStarts)
    episodeEnergy_kWh(j) = sum(requiredDischarge_kW( ...
        episodeStarts(j):episodeEnds(j))) * dt_h;
end
largestEpisodeAC_kWh = max([0; episodeEnergy_kWh]);
capacityLowerBound_kWh = largestEpisodeAC_kWh / ...
    (battery.etaDischarge * (battery.socMax - battery.socMin));
assert(capacity_kWh >= capacityLowerBound_kWh - tol, ...
    'The optimized capacity is below the physical energy lower bound.');

%% Return the model result
result.battery = battery;
result.capacity_kWh = capacity_kWh;
result.dt_h = dt_h;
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
result.throughput_kWh = throughput_kWh;
result.losses_kWh = losses_kWh;
result.peakTargetMet = all(grid_kW <= peakTarget_kW + tol);
result.terminalSocRestored = abs(energy_kWh(end) - energy_kWh(1)) < tol;
result.largestEpisodeAC_kWh = largestEpisodeAC_kWh;
result.capacityLowerBound_kWh = capacityLowerBound_kWh;
result.capacityExitflag = double(capacityExitflag);
result.dispatchExitflag = double(dispatchExitflag);
result.capacitySolverInfo = capacitySolverInfo;
result.dispatchSolverInfo = dispatchSolverInfo;
end
