function [load_kW, rawTime, csvFile] = import_industrial_load_profiles(csvFile, plant)
% Read the original interval labels and kW for selected plants without filling gaps.
plant = string(plant);
plant = plant(:);
if csvFile == ""
    projectDir = fileparts(mfilename('fullpath'));
    csvFile = string(fullfile(projectDir, 'Data', 'LoadProfile_30IPs_2017.csv'));
end
assert(isfile(csvFile), 'CSV file was not found: %s', csvFile);
importOptions = detectImportOptions(csvFile, 'Delimiter', ';', ...
    'NumHeaderLines', 1, 'VariableNamingRule', 'preserve');
assert(ismember('Time stamp', importOptions.VariableNames), 'Expected a Time stamp column.');
assert(all(plant ~= "Time stamp" & ismember(plant, importOptions.VariableNames)), ...
    'A plant column was not found. Requested: %s. Available: %s', ...
    strjoin(plant, ', '), strjoin(importOptions.VariableNames(2:end), ', '));
importOptions = setvartype(importOptions, 'Time stamp', 'string');
importOptions = setvartype(importOptions, cellstr(plant), 'double');
importOptions.SelectedVariableNames = [{'Time stamp'}, cellstr(plant)'];
data = readtable(csvFile, importOptions);
rawTime = strtrim(data.("Time stamp"));
load_kW = data{:, cellstr(plant)};
end
