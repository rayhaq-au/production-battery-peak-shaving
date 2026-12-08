function result = optimize_annual_battery_cost(load_kW, dt_h, settings, annualization, rate)
% Use supporting cuts on cumulative storage deficits to size the battery.

N = numel(load_kW);
eta = 0.95;
usableFraction = 0.80;
basePeak = max(load_kW);

% Variables: power, nominal capacity, annual peak, and energy-loss cost.
f = [annualization*settings.PowerCapex_EUR_per_kW; ...
     annualization*settings.EnergyCapex_EUR_per_kWh; rate; 1];
A = [-1 0 -1 0];
b = -basePeak;
lb = [0; 0; max(0,basePeak-settings.MaxBatteryPower_kW); 0];
ub = [settings.MaxBatteryPower_kW; Inf; basePeak; Inf];
options = optimoptions('linprog', 'Display', 'none', 'ConstraintTolerance', 1e-8);
lossFactor = settings.EnergyRate_EUR_per_kWh * dt_h * (1/eta^2-1);

for iteration = 1:500
    [x, objective, flag] = linprog(f, A, b, [], [], lb, ub, options);
    assert(flag == 1, 'Plant screening LP failed with exit flag %d.', flag);
    power = x(1);
    peak = x(3);
    delta = load_kW - peak;
    lossCost = lossFactor * sum(max(delta,0));
    % The shortfall is the top of three affine expressions. At the trial
    % point each winning branch supplies one supporting line for LP cuts.
    [q, branch] = max([delta*dt_h/eta, delta*dt_h*eta, ...
        repmat(-eta*dt_h*power,N,1)], [], 2);
    slope = (branch==1) * (dt_h/eta) + (branch==2) * (dt_h*eta);

    cumulative = [0; cumsum([q; q])];
    minimum = cummin(cumulative);
    [largestDeficit, stop] = max(cumulative-minimum);
    capacity = largestDeficit / usableFraction;
    needsRechargeCut = sum(q) > 1e-7;
    needsCapacityCut = capacity > x(2) + 1e-7;
    needsLossCut = lossCost > x(end) + 1e-7;

    if ~needsRechargeCut && ~needsCapacityCut && ~needsLossCut
        break
    end
    if needsRechargeCut
        g = deficitGradient((1:N)', branch, slope, eta, dt_h);
        A(end+1,:) = g; %#ok<AGROW>
        b(end+1,1) = g*x - sum(q); %#ok<AGROW>
    end
    if needsCapacityCut
        start = find(cumulative(1:stop) == minimum(stop), 1, 'last');
        slots = mod((start:stop-1)'-1,N)+1;
        g = deficitGradient(slots, branch, slope, eta, dt_h);
        A(end+1,:) = g + [0 -usableFraction 0 0]; %#ok<AGROW>
        b(end+1,1) = g*x - largestDeficit; %#ok<AGROW>
    end
    if needsLossCut
        g = [0 0 -lossFactor*nnz(delta>0) 0];
        A(end+1,:) = g + [0 0 0 -1]; %#ok<AGROW>
        b(end+1,1) = g*x - lossCost; %#ok<AGROW>
    end
end
assert(~needsRechargeCut && ~needsCapacityCut && ~needsLossCut, ...
    'Plant screening did not close the sizing and dispatch bounds.');
assert(abs(objective - (f(1)*power + f(2)*capacity + rate*peak + lossCost)) < 1e-4, ...
    'Plant screening cost and LP lower bound disagree.');

investment = settings.PowerCapex_EUR_per_kW*power + settings.EnergyCapex_EUR_per_kWh*capacity;
if power > 1e-5
    investment = investment + settings.FixedInstallation_EUR;
end
demandSaving = rate * (basePeak-peak);
annualEquipment = annualization * investment;
savings = demandSaving - annualEquipment - lossCost;
if savings <= 1e-5
    power = 0;
    capacity = 0;
    peak = basePeak;
    investment = 0;
    demandSaving = 0;
    lossCost = 0;
    annualEquipment = 0;
    savings = 0;
end
result = struct('DemandCharge_EUR_per_kW_year', rate, ...
    'AnnualGridPeak_kW', peak, ...
    'AnnualPeakReduction_pct', 100 * (basePeak - peak) / max(basePeak,eps), ...
    'BatteryPower_kW', power, 'BatteryCapacity_kWh', capacity, 'Investment_EUR', investment, ...
    'AnnualDemandSaving_EUR', demandSaving, 'AnnualLossCost_EUR', lossCost, ...
    'AnnualEquipmentAndOM_EUR', annualEquipment, 'AnnualNetSavings_EUR', savings);
end

function g = deficitGradient(slots, branch, slope, eta, dt_h)
g = [-eta*dt_h*nnz(branch(slots)==3), 0, -sum(slope(slots)), 0];
end
