function [capacity, status] = minimum_capacity_for_peak_limit(load_kW, dt_h, peakLimit, powerLimit)
% At a fixed cap the required discharge and maximum charge are known.
capacity = NaN;
requiredDischarge = max(load_kW - peakLimit, 0);
maxCharge = min(powerLimit, max(peakLimit - load_kW, 0));
if max(requiredDischarge) > powerLimit + 1e-8
    status = "Insufficient battery power";
    return
end
shortfall = (requiredDischarge / 0.95 - 0.95 * maxCharge) * dt_h;
if sum(shortfall) > 1e-8
    status = "Insufficient recharge headroom";
    return
end
% The largest cumulative deficit sets the usable kWh. A second copy
% includes deficits spanning the cyclic year boundary. A full-cycle sum
% is nonpositive, so including a second full cycle cannot increase it.
cumulative = [0; cumsum([shortfall; shortfall])];
capacity = max(cumulative - cummin(cumulative)) / (0.90 - 0.10);
status = "Feasible";
end
