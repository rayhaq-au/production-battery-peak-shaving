function [result, dispatch] = optimize_annual_battery_dispatch(model, settings, annualization, demandRate)
% Optimize dispatch and storage size with a single annual billed peak.
N = numel(model.load_kW);
energyRatePerSlot = settings.EnergyRate_EUR_per_kWh * model.dt_h;
f = [energyRatePerSlot*ones(N,1); -energyRatePerSlot*ones(N,1); ...
    zeros(N+1,1); annualization*settings.EnergyCapex_EUR_per_kWh; ...
    annualization*settings.PowerCapex_EUR_per_kW; demandRate];
[x, objective, flag] = linprog(f, model.A, model.b, model.Aeq, model.beq, ...
    model.lb, model.ub, model.options);
assert(flag == 1, 'Full-year cost solver did not reach an optimum. Exit flag %d.', flag);
tol = 1e-5;
assert(max(model.A*x-model.b) < tol && max(abs(model.Aeq*x-model.beq)) < tol, ...
    'The annual solution violates a physical limit.');
assert(all(x >= model.lb - tol & x <= model.ub + tol), 'The annual solution violates a variable bound.');
charge = x(1:N);
discharge = x(N+1:2*N);
assert(~any(charge > tol & discharge > tol), 'Simultaneous charging and discharging detected.');
capacity = max(0,x(3*N+2));
power = max(0,x(3*N+3));
usableStored = x(2*N+1:3*N+1);
capacityCost = settings.EnergyCapex_EUR_per_kWh*capacity + settings.PowerCapex_EUR_per_kW*power;
baseDemand_Bill = demandRate * model.baselinePeak_kW;
assert(abs(objective - (demandRate * x(end) + ...
    energyRatePerSlot * sum(charge - discharge) + annualization*capacityCost)) < 1e-3, ...
    'Cost does not reconcile to the solver objective.');
if power > tol
    capacityCost = capacityCost + settings.FixedInstallation_EUR;
end
netSavings = baseDemand_Bill - objective - ...
    annualization * settings.FixedInstallation_EUR * double(power > tol);
if netSavings <= tol
    charge(:) = 0;
    discharge(:) = 0;
    usableStored(:) = 0;
    capacity = 0;
    power = 0;
    capacityCost = 0;
    netSavings = 0;
end

grid = model.load_kW + charge - discharge;
annualBaselinePeak = model.baselinePeak_kW;
annualGridPeak = max(grid);
gridLoss_kWh = sum(charge - discharge) * model.dt_h;
conversionLoss_kWh = sum(0.05 * charge + (1/0.95 - 1) * discharge) * model.dt_h;
assert(abs(gridLoss_kWh - conversionLoss_kWh) < tol, 'Annual energy balance failed.');
demandSaving = demandRate * (annualBaselinePeak - annualGridPeak);
energyLossCost = settings.EnergyRate_EUR_per_kWh * gridLoss_kWh;
annualEquipmentAndOM = annualization * capacityCost;
assert(abs(netSavings - (demandSaving - energyLossCost - annualEquipmentAndOM)) < 1e-3, ...
    'Annual cost components do not reconcile.');
result = struct('DemandCharge_EUR_per_kW_year', demandRate, ...
    'AnnualGridPeak_kW', annualGridPeak, ...
    'AnnualPeakReduction_pct', 100 * (annualBaselinePeak - annualGridPeak) / max(annualBaselinePeak, eps), ...
    'BatteryPower_kW', power, 'BatteryCapacity_kWh', capacity, 'Investment_EUR', capacityCost, ...
    'AnnualDemandSaving_EUR', demandSaving, 'AnnualLossCost_EUR', energyLossCost, ...
    'AnnualEquipmentAndOM_EUR', annualEquipmentAndOM, 'AnnualNetSavings_EUR', netSavings);
stored = usableStored + 0.1*capacity;
dispatch = struct('grid_kW', grid, 'charge_kW', charge, 'discharge_kW', discharge, ...
    'stored_kWh', stored, 'elapsed_h', (0:N)' * model.dt_h);
end
