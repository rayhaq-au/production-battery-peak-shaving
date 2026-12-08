function dispatch = simulate_headroom_dispatch(load_kW, dt_h, peakTarget_kW, battery)
% Charge with available grid headroom and discharge at the demand limit.

load_kW = load_kW(:);
N = numel(load_kW);
Emin_kWh = battery.socMin * battery.capacity_kWh;
Emax_kWh = battery.socMax * battery.capacity_kWh;
charge_kW = zeros(N, 1);
discharge_kW = zeros(N, 1);
energy_kWh = zeros(N + 1, 1);
energy_kWh(1) = battery.socInitial * battery.capacity_kWh;

for k = 1:N
    headroom_kW = peakTarget_kW - load_kW(k);
    if headroom_kW >= 0
        refill_kW = max(0, (Emax_kWh - energy_kWh(k)) / (battery.etaCharge * dt_h));
        charge_kW(k) = min([headroom_kW, battery.chargeMax_kW, refill_kW]);
    else
        available_kW = max(0, (energy_kWh(k) - Emin_kWh) * battery.etaDischarge / dt_h);
        discharge_kW(k) = min([-headroom_kW, battery.dischargeMax_kW, available_kW]);
    end
    energy_kWh(k + 1) = energy_kWh(k) + ...
        (battery.etaCharge * charge_kW(k) - discharge_kW(k) / battery.etaDischarge) * dt_h;
end

grid_kW = load_kW + charge_kW - discharge_kW;
chargedAC_kWh = sum(charge_kW) * dt_h;
dischargedAC_kWh = sum(discharge_kW) * dt_h;
losses_kWh = (1 - battery.etaCharge) * chargedAC_kWh + ...
    (1 / battery.etaDischarge - 1) * dischargedAC_kWh;
storedEnergyChange_kWh = energy_kWh(end) - energy_kWh(1);
tol = 1e-6;
assert(all(energy_kWh >= Emin_kWh - tol & energy_kWh <= Emax_kWh + tol), ...
    'Battery energy exceeds SOC limits.');
assert(all(charge_kW <= battery.chargeMax_kW + tol & discharge_kW <= battery.dischargeMax_kW + tol), ...
    'Battery power exceeds its limits.');
assert(all(grid_kW >= -tol), 'Grid import fell below zero.');
assert(abs(sum(grid_kW - load_kW) * dt_h - losses_kWh - storedEnergyChange_kWh) < tol, ...
    'Dispatch energy accounting failed.');

dispatch = struct('charge_kW', charge_kW, 'discharge_kW', discharge_kW, ...
    'grid_kW', grid_kW, 'energy_kWh', energy_kWh, 'soc', energy_kWh / battery.capacity_kWh, ...
    'gridPeak_kW', max(grid_kW), 'chargedAC_kWh', chargedAC_kWh, 'dischargedAC_kWh', dischargedAC_kWh, ...
    'throughput_kWh', chargedAC_kWh + dischargedAC_kWh, 'losses_kWh', losses_kWh, ...
    'storedEnergyChange_kWh', storedEnergyChange_kWh);
end
