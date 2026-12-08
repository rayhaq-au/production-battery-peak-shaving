function rates = german_2017_demand_rates(rateCount)
% Medium-voltage annual demand rates for at least 2,500 full-load hours.

berlin = "https://www.stromnetz.berlin/files/globalassets/dokumente/entgelte/zugang/entgelte-01.01.2017/nne-b-2017.pdf#page=3";
westnetz = "https://www.westnetz.de/content/dam/revu-global/westnetz/documents/ueber-westnetz/unser-netz/netzentgelte-strom/preisblaetter-westnetz-strom-2017.pdf#page=1";
amount = linspace(35.19, 83.77, rateCount)';
label = repmat("Interpolated", rateCount, 1);
label([1 end]) = ["Berlin"; "Westnetz"];
source = strings(rateCount, 1);
source([1 end]) = [berlin; westnetz];
rates = table(label, amount, source, 'VariableNames', ...
    {'TariffCase','DemandCharge_EUR_per_kW_year','TariffSource'});
end
