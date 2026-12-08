function data = prepare_2017_load_profiles(csvFile, plants)
% Validate the published 2017 interval sequence and prepare both gap cases.
[raw_kW, rawTime, csvFile] = import_industrial_load_profiles(csvFile, plants);
dt_h = 0.25;
windowStart = datetime(2017,1,1);
windowEnd = datetime(2018,1,1);
repeated = endsWith(rawTime, " b");
intervalEnd = datetime(regexprep(rawTime, " b$", ""), 'InputFormat', 'dd.MM.yyyy HH:mm:ss');
nominalLabels = (windowStart + minutes(15):minutes(15):windowEnd)';
assert(isequal(intervalEnd(~repeated), nominalLabels), 'Unexpected gap or ordering in the published labels.');
repeatRows = find(repeated);
if ~isempty(repeatRows)
    assert(numel(repeatRows) == 4 && all(diff(repeatRows) == 1) && ...
        repeatRows(1) > 4 && isequal(intervalEnd(repeatRows), intervalEnd(repeatRows-4)), ...
        'The repeated autumn intervals do not match the preceding four labels.');
end
% Retain all published 15-minute rows, including the repeated autumn hour.
intervalStart = intervalEnd - minutes(15);
monthId = month(intervalStart);
assert(all(year(intervalStart) == 2017) && all(diff(monthId) >= 0), 'Unexpected billing period.');
assert(all(isnan(raw_kW(:)) | (isfinite(raw_kW(:)) & raw_kW(:) >= 0)), ...
    'The file contains invalid demand values.');

missing = isnan(raw_kW);
load_kW = raw_kW;
stress_kW = raw_kW;
% Match each gap to observed values on the same weekday and quarter-hour
% within its calendar month. For a stress case, use that month's peak.
weekdayId = weekday(intervalStart);
slotOfDay = round(minutes(timeofday(intervalStart)) / 15);
for plantIndex = 1:size(raw_kW,2)
    for k = find(missing(:,plantIndex))'
        observedMonth = ~missing(:,plantIndex) & monthId == monthId(k);
        comparable = observedMonth & weekdayId == weekdayId(k) & slotOfDay == slotOfDay(k);
        assert(any(comparable), 'A missing value has no comparable readings in its month.');
        load_kW(k,plantIndex) = median(raw_kW(comparable,plantIndex));
        stress_kW(k,plantIndex) = max(raw_kW(observedMonth,plantIndex));
    end
end
data = struct('csvFile', csvFile, 'load_kW', load_kW, 'raw_kW', raw_kW, ...
    'stress_kW', stress_kW, 'rawTime', rawTime, 'repeated', repeated, ...
    'missing', missing, 'intervalStart', intervalStart, 'monthId', monthId, 'dt_h', dt_h);
end
