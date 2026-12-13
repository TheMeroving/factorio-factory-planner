-- Programmazione lineare: simplex a due fasi su tableau denso, regola di Bland
-- (nessun ciclo infinito su problemi degeneri). Tutte le variabili sono >= 0.
-- Pensato per problemi piccoli (decine o poche centinaia di variabili).
--
-- Uso con variabili per nome:
--   local lp = LP.new()
--   lp:add({ x = 2, y = 1 }, "<=", 900)
--   lp:maximize({ x = 1 })
--   local res = lp:solve()  -- res.status, res.values.x, res.value

local LP = {}
LP.__index = LP

local EPS = 1e-9
local FEAS_EPS = 1e-6
local MAX_ITER = 100000

local function pivot(T, obj, m, width, r, col)
  local prow = T[r]
  local p = prow[col]
  for j = 1, width do prow[j] = prow[j] / p end
  for i = 1, m do
    if i ~= r then
      local row = T[i]
      local f = row[col]
      if f ~= 0 then
        for j = 1, width do row[j] = row[j] - f * prow[j] end
      end
    end
  end
  local f = obj[col]
  if f ~= 0 then
    for j = 1, width do obj[j] = obj[j] - f * prow[j] end
  end
end

-- Riga obiettivo ridotta (z_j - c_j) per un problema di massimo con costi c.
local function make_obj(T, basis, m, ncols, c)
  local width = ncols + 1
  local obj = {}
  for j = 1, width do obj[j] = 0 end
  for j, v in pairs(c) do obj[j] = -v end
  for i = 1, m do
    local cb = c[basis[i]]
    if cb and cb ~= 0 then
      local row = T[i]
      for j = 1, width do obj[j] = obj[j] + cb * row[j] end
    end
  end
  return obj
end

local function run(T, basis, m, ncols, obj, max_col)
  local width = ncols + 1
  for _ = 1, MAX_ITER do
    local enter
    for j = 1, max_col do
      if obj[j] < -EPS then enter = j; break end
    end
    if not enter then return "optimal" end
    local leave, best
    for i = 1, m do
      local a = T[i][enter]
      if a > EPS then
        local ratio = T[i][width] / a
        if leave == nil or ratio < best - EPS
          or (ratio <= best + EPS and basis[i] < basis[leave]) then
          leave, best = i, ratio
        end
      end
    end
    if not leave then return "unbounded" end
    pivot(T, obj, m, width, leave, enter)
    basis[leave] = enter
  end
  return "iteration_limit"
end

-- n: numero di variabili; constraints: { {coeffs = {[j] = a}, op = "<="|">="|"=", rhs = b} }
-- objective: {[j] = c} da massimizzare.
-- Ritorna { status = "optimal"|"infeasible"|"unbounded"|"iteration_limit", x = {...}, value = v }
function LP.solve_raw(n, constraints, objective)
  local m = #constraints
  local rows, n_slack, n_art = {}, 0, 0
  for i, c in ipairs(constraints) do
    local sign = (c.rhs < 0) and -1 or 1
    local op = c.op
    if sign < 0 then
      if op == "<=" then op = ">=" elseif op == ">=" then op = "<=" end
    end
    rows[i] = { coeffs = c.coeffs, sign = sign, op = op, rhs = c.rhs * sign }
    if op ~= "=" then n_slack = n_slack + 1 end
    if op ~= "<=" then n_art = n_art + 1 end
  end

  local ncols = n + n_slack + n_art
  local width = ncols + 1
  local art_start = n + n_slack + 1
  local slack_col, art_col = n, n + n_slack
  local T, basis = {}, {}
  for i, r in ipairs(rows) do
    local row = {}
    for j = 1, width do row[j] = 0 end
    for j, a in pairs(r.coeffs) do row[j] = row[j] + a * r.sign end
    row[width] = r.rhs
    if r.op == "<=" then
      slack_col = slack_col + 1; row[slack_col] = 1; basis[i] = slack_col
    elseif r.op == ">=" then
      slack_col = slack_col + 1; row[slack_col] = -1
      art_col = art_col + 1; row[art_col] = 1; basis[i] = art_col
    else
      art_col = art_col + 1; row[art_col] = 1; basis[i] = art_col
    end
    T[i] = row
  end

  -- Fase 1: minimizzare la somma delle artificiali.
  if n_art > 0 then
    local c1 = {}
    for j = art_start, ncols do c1[j] = -1 end
    local obj = make_obj(T, basis, m, ncols, c1)
    local status = run(T, basis, m, ncols, obj, ncols)
    if status ~= "optimal" then return { status = status } end
    if obj[width] < -FEAS_EPS then return { status = "infeasible" } end
    -- Porta fuori base le artificiali rimaste a zero.
    local dummy = {}
    for j = 1, width do dummy[j] = 0 end
    for i = 1, m do
      if basis[i] >= art_start then
        for j = 1, art_start - 1 do
          if math.abs(T[i][j]) > EPS then
            pivot(T, dummy, m, width, i, j)
            basis[i] = j
            break
          end
        end
      end
    end
  end

  -- Fase 2: obiettivo reale, artificiali escluse.
  local obj = make_obj(T, basis, m, ncols, objective)
  local status = run(T, basis, m, ncols, obj, art_start - 1)
  if status ~= "optimal" then return { status = status } end

  local x = {}
  for j = 1, n do x[j] = 0 end
  for i = 1, m do
    if basis[i] <= n then x[basis[i]] = T[i][width] end
  end
  local value = 0
  for j, v in pairs(objective) do value = value + v * x[j] end
  return { status = "optimal", x = x, value = value }
end

function LP.new()
  return setmetatable({ index = {}, names = {}, constraints = {}, objective = {} }, LP)
end

function LP:var(name)
  local j = self.index[name]
  if not j then
    j = #self.names + 1
    self.names[j] = name
    self.index[name] = j
  end
  return j
end

function LP:add(coeffs, op, rhs)
  local c = {}
  for name, a in pairs(coeffs) do
    if a ~= 0 then
      local j = self:var(name)
      c[j] = (c[j] or 0) + a
    end
  end
  self.constraints[#self.constraints + 1] = { coeffs = c, op = op, rhs = rhs }
end

function LP:maximize(coeffs)
  for name, a in pairs(coeffs) do
    local j = self:var(name)
    self.objective[j] = (self.objective[j] or 0) + a
  end
end

function LP:solve()
  local res = LP.solve_raw(#self.names, self.constraints, self.objective)
  if res.x then
    local values = {}
    for j, name in ipairs(self.names) do values[name] = res.x[j] end
    res.values = values
  end
  return res
end

-- Copia del problema: i vincoli aggiunti alla copia non toccano l'originale.
function LP:clone()
  local c = LP.new()
  for name, j in pairs(self.index) do c.index[name] = j end
  for j, name in ipairs(self.names) do c.names[j] = name end
  for i, con in ipairs(self.constraints) do c.constraints[i] = con end
  for j, v in pairs(self.objective) do c.objective[j] = v end
  return c
end

-- Branch-and-bound in profondità: le variabili in int_names devono essere intere.
-- Ritorna (risultato migliore o nil, true se il limite di nodi è stato raggiunto).
function LP:solve_integer(int_names, max_nodes)
  max_nodes = max_nodes or 500
  local best, nodes = nil, 0
  local stack = { {} }
  while #stack > 0 do
    if nodes >= max_nodes then return best, true end
    local bounds = table.remove(stack)
    nodes = nodes + 1
    local sub = self:clone()
    for _, b in ipairs(bounds) do sub:add({ [b[1]] = 1 }, b[2], b[3]) end
    local res = sub:solve()
    if res.status == "unbounded" and nodes == 1 then return res, false end
    if res.status == "optimal" and (not best or res.value > best.value + 1e-6) then
      local var, dist
      for _, name in ipairs(int_names) do
        local v = res.values[name] or 0
        local f = math.min(v - math.floor(v), math.ceil(v) - v)
        if f > 1e-6 and (not dist or f > dist) then var, dist = name, f end
      end
      if not var then
        for _, name in ipairs(int_names) do
          res.values[name] = math.floor((res.values[name] or 0) + 0.5)
        end
        best = res
      else
        local v = res.values[var]
        local down, up = {}, {}
        for i, b in ipairs(bounds) do down[i] = b; up[i] = b end
        down[#down + 1] = { var, "<=", math.floor(v) }
        up[#up + 1] = { var, ">=", math.ceil(v) }
        stack[#stack + 1] = down
        stack[#stack + 1] = up -- esplorato per primo
      end
    end
  end
  return best, false
end

return LP
