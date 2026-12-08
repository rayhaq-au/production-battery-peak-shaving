function [load_kW, intervalStart, endDate, dt_h, csvFile] = import_industrial_load_window(csvFile, plant, startDate, numDays)
% Read one continuous 15-minute window in the Braeuer industrial CSV format.
% The timestamps recorded in the source are interval ends.
assert(~isnat(startDate) && isempty(startDate.TimeZone) && ...
    startDate == dateshift(startDate, 'start', 'day'), ...
    'Use a local calendar date at midnight, without a time zone.');

[load_kW, rawTime, csvFile] = import_industrial_load_profiles(csvFile, plant);
dt_h = 0.25;
% Parse the alternate October labels to detect repeated local clock times.
% The sequence check below rejects windows crossing a repeated hour.
intervalEnd = datetime(regexprep(rawTime, " b$", ""), 'InputFormat', 'dd.MM.yyyy HH:mm:ss');
endDate = startDate + days(numDays);
inWindow = intervalEnd > startDate & intervalEnd <= endDate;
intervalEnd = intervalEnd(inWindow);
expectedEnd = (startDate + minutes(15):minutes(15):endDate)';
assert(isequal(intervalEnd, expectedEnd), ...
    ['Selected date window must contain every 15-minute interval exactly once. ', ...
     'Check date coverage, clock changes, and duplicate or missing timestamps.']);
load_kW = load_kW(inWindow);
assert(all(isfinite(load_kW) & load_kW >= 0), ...
    'The selected plant and window contain missing or invalid demand values.');
intervalStart = intervalEnd - minutes(15);
end
