function model = build_annual_dispatch_model(load_kW, dt_h, maxPower)
% Sparse LP variable order: charge, discharge, usable stored energy at
% interval boundaries, nominal capacity, power rating, and annual peak.
N = numel(load_kW);
I = speye(N);
Z = sparse(N,N);
emptyEnergy = sparse(N,N+1);
blank = sparse(N,1);
idx = (1:N)';
dynamics = sparse([idx;idx], [idx;idx+1], [-ones(N,1);ones(N,1)], N, N+1);
firstLast = sparse(1,[1 N+1],[-1 1],1,N+1);
powerColumn = sparse(ones(N,1));
storedColumn = sparse(ones(N+1,1));
model.A = [I, Z, emptyEnergy, blank, -powerColumn, blank; ...
    Z, I, emptyEnergy, blank, -powerColumn, blank; ...
    I, -I, emptyEnergy, blank, blank, -powerColumn; ...
    sparse(N+1,2*N), speye(N+1), -0.8*storedColumn, sparse(N+1,2)];
model.b = [zeros(2*N,1); -load_kW; zeros(N+1,1)];
model.Aeq = [-0.95 * dt_h * I, dt_h / 0.95 * I, dynamics, sparse(N,3); ...
    sparse(1,2*N), firstLast, sparse(1,3)];
model.beq = zeros(N+1,1);
model.baselinePeak_kW = max(load_kW);
model.lb = [zeros(3*N+3,1); max(0, model.baselinePeak_kW - maxPower)];
maxCharge = min(maxPower, model.baselinePeak_kW - load_kW);
model.ub = [maxCharge; min(maxPower,load_kW); Inf(N+2,1); maxPower; model.baselinePeak_kW];
model.dt_h = dt_h;
model.load_kW = load_kW;
model.options = optimoptions('linprog', 'Display', 'none');
end
