-- Logica di pianificazione, indipendente dalla GUI e dall'API del gioco.
--
-- Modalità 1 (domanda): prodotti richiesti in pezzi/min -> macchine e materie prime.
-- Modalità 2 (risorse): risorse disponibili/min + prodotti con percentuali ->
--   massima produzione possibile nel rapporto richiesto.
--
-- Regola della frontiera (modalità 2), per ogni ingrediente X:
--   1. X è nella lista utente               -> foglia (si usa la portata data)
--   2. X si costruisce per intero dalla lista -> si espande con la sua ricetta
--   3. altrimenti                            -> X è "mancante": entra in lista come ??
-- I prodotti richiesti si espandono sempre.
-- Il combustibile delle macchine (es. carbone delle fornaci) è un ingrediente
-- vero, ma non conta per decidere se un item è costruibile: se manca viene
-- proposto lui stesso con ??, non il prodotto della fornace.

local Model = require("scripts.model")
local LP = require("scripts.lp")

local P = {}

local function sorted_keys(t)
  local list = {}
  for k in pairs(t) do list[#list + 1] = k end
  table.sort(list)
  return list
end
P.sorted_keys = sorted_keys

-- Item costruibili usando solo gli item di supply_set (punto fisso, senza combustibile).
function P.buildable(model, supply_set)
  local buildable = {}
  local changed = true
  while changed do
    changed = false
    for key, rname in pairs(model.chosen) do
      if not buildable[key] and not supply_set[key] then
        local ok = true
        for ing in pairs(model.recipes[rname].ingredients) do
          if not (supply_set[ing] or buildable[ing]) then ok = false; break end
        end
        if ok then buildable[key] = true; changed = true end
      end
    end
  end
  return buildable
end

-- Espande il grafo dai prodotti richiesti, combustibile compreso. is_leaf(chiave)
-- decide dove fermarsi (mai sui prodotti richiesti). Ritorna:
--   { recipes = {nomi in ordine di scoperta}, leaves = {[chiave] = true},
--     items = {[chiave] = true}, unproducible = {chiavi richieste senza ricetta} }
function P.expand(model, targets, is_leaf, machine_idx)
  local recipes, used, leaves, items, unproducible = {}, {}, {}, {}, {}
  local visited, queue, head = {}, {}, 1
  for _, k in ipairs(targets) do queue[#queue + 1] = { key = k, target = true } end
  while queue[head] do
    local e = queue[head]; head = head + 1
    if not visited[e.key] then
      visited[e.key] = true
      items[e.key] = true
      local rname = model.chosen[e.key]
      if not e.target and is_leaf(e.key) then
        leaves[e.key] = true
      elseif not rname then
        leaves[e.key] = true
        if e.target then unproducible[#unproducible + 1] = e.key end
      elseif not used[rname] then
        used[rname] = true
        recipes[#recipes + 1] = rname
        local rec = model.recipes[rname]
        for k in pairs(rec.products) do items[k] = true end
        for _, ing in ipairs(sorted_keys(Model.inputs(model, rname, machine_idx))) do
          queue[#queue + 1] = { key = ing }
        end
      end
    end
  end
  return { recipes = recipes, leaves = leaves, items = items, unproducible = unproducible }
end

-- Espansione della modalità 2 a partire dalle sole voci inserite dall'utente.
function P.expand_supply(model, targets, user_set, machine_idx)
  local buildable = P.buildable(model, user_set)
  local exp = P.expand(model, targets, function(k) return user_set[k] or not buildable[k] end, machine_idx)
  local missing = {}
  for _, k in ipairs(sorted_keys(exp.leaves)) do
    if not user_set[k] then missing[#missing + 1] = k end
  end
  exp.missing = missing
  return exp
end

-- Allinea la lista risorse: le voci "user" restano, le voci "auto" vengono
-- ricalcolate (aggiunte se mancano, tolte se non servono più).
-- Una voce auto con una portata inserita vale come risorsa disponibile, come
-- una voce user; senza portata (??) non conta. La portata inserita per una voce
-- auto viene ricordata in supply.auto_rates.
-- supply = { entries = { {key, rate, origin} }, auto_rates = {[chiave] = portata} }
function P.sync_supply(model, target_keys, supply, machine_idx)
  supply.auto_rates = supply.auto_rates or {}
  local available, user_set, entries = {}, {}, {}
  for _, e in ipairs(supply.entries) do
    if e.origin == "user" then
      entries[#entries + 1] = e
      if e.key then user_set[e.key] = true; available[e.key] = true end
    elseif e.rate and e.rate > 0 then
      supply.auto_rates[e.key] = e.rate
      available[e.key] = true
    end
  end
  local exp = P.expand_supply(model, target_keys, available, machine_idx)
  local unproducible = {}
  for _, k in ipairs(exp.unproducible) do unproducible[k] = true end
  for _, k in ipairs(sorted_keys(exp.leaves)) do
    if not user_set[k] and not unproducible[k] then
      entries[#entries + 1] = { key = k, rate = supply.auto_rates[k], origin = "auto" }
    end
  end
  supply.entries = entries
  return exp
end

-- Percentuali effettive: i valori impostati restano, i vuoti (nil) si dividono
-- in parti uguali il resto fino a 100. Se la somma supera 100 si normalizza.
function P.effective_pcts(targets)
  local set_sum, n_auto = 0, 0
  for _, t in ipairs(targets) do
    if t.pct then set_sum = set_sum + t.pct else n_auto = n_auto + 1 end
  end
  local auto_value = n_auto > 0 and math.max(0, 100 - set_sum) / n_auto or 0
  local pcts, total = {}, 0
  for i, t in ipairs(targets) do
    pcts[i] = t.pct or auto_value
    total = total + pcts[i]
  end
  if total > 0 then
    for i = 1, #pcts do pcts[i] = pcts[i] * 100 / total end
  end
  return pcts
end

local function add_recipe_columns(model, recipes, machine_idx)
  local nets, machines = {}, {}
  for _, rname in ipairs(recipes) do
    nets[rname], machines[rname] = Model.net(model, rname, machine_idx)
  end
  return nets, machines
end

local function item_row(nets, recipes, key)
  local coeffs = {}
  for _, rname in ipairs(recipes) do
    local a = nets[rname][key]
    if a and a ~= 0 then coeffs["x:" .. rname] = a end
  end
  return coeffs
end

-- Rango di ogni ricetta: 0 per chi produce i prodotti richiesti, poi +1 per
-- ogni passo verso le materie prime (cammino più lungo; i cicli si fermano).
local function recipe_ranks(model, recipes, machine_idx)
  local producers = {}
  for _, r in ipairs(recipes) do
    for k in pairs(model.recipes[r].products) do
      producers[k] = producers[k] or {}
      table.insert(producers[k], r)
    end
  end
  local rank = {}
  for _, r in ipairs(recipes) do rank[r] = 0 end
  for _ = 1, #recipes do
    local changed = false
    for _, r in ipairs(recipes) do
      for k in pairs(Model.inputs(model, r, machine_idx)) do
        for _, p in ipairs(producers[k] or {}) do
          if p ~= r and rank[p] < rank[r] + 1 then rank[p] = rank[r] + 1; changed = true end
        end
      end
    end
    if not changed then break end
  end
  return rank
end

local function sorted_flows(map, first)
  local list = {}
  for _, k in ipairs(sorted_keys(map)) do
    local e = { key = k, rate = map[k] }
    if k == first then table.insert(list, 1, e) else list[#list + 1] = e end
  end
  return list
end

-- Righe della tabella, dai prodotti finali alle materie prime:
-- { recipe, machine, group, count, count_ceil, utilization, products = { {key, rate} },
--   ingredients = { {key, rate, fuel} }, power (W), pollution (/min), burner }
-- totals = { machines, power, pollution }
-- fixed: { [ricetta] = macchine intere } (opzione macchine intere), altrimenti nil.
local function recipe_rows(model, recipes, values, machines, nets, machine_idx, fixed)
  local rank = recipe_ranks(model, recipes, machine_idx)
  local rows, order = {}, {}
  for i, rname in ipairs(recipes) do order[rname] = i end
  for _, rname in ipairs(recipes) do
    local count = values["x:" .. rname] or 0
    if count > 1e-9 then
      local rec, m = model.recipes[rname], machines[rname]
      local _, group = Model.machines_for(model, rec)
      local products, ingredients = {}, {}
      for k, a in pairs(nets[rname]) do
        local v = a * count
        if v > 1e-9 then products[k] = v elseif v < -1e-9 then ingredients[k] = -v end
      end
      local ceil = math.ceil(count - 1e-6)
      if fixed and fixed[rname] then ceil = math.max(ceil, fixed[rname]) end
      local ing_list = sorted_flows(ingredients)
      for _, e in ipairs(ing_list) do e.fuel = (e.key == m.fuel) end
      rows[#rows + 1] = {
        recipe = rname, machine = m.name, group = group,
        count = count, count_ceil = ceil, utilization = count / ceil,
        products = sorted_flows(products, rec.main_product or ("item/" .. rname)),
        ingredients = ing_list,
        power = (m.power or 0) * count + (m.drain or 0) * ceil,
        pollution = (m.pollution or 0) * count * (rec.emissions_multiplier or 1),
        burner = m.fuel ~= nil,
      }
    end
  end
  table.sort(rows, function(a, b)
    if rank[a.recipe] ~= rank[b.recipe] then return rank[a.recipe] < rank[b.recipe] end
    return order[a.recipe] < order[b.recipe]
  end)
  local totals = { machines = 0, power = 0, pollution = 0 }
  for _, r in ipairs(rows) do
    totals.machines = totals.machines + r.count_ceil
    if not r.burner then totals.power = totals.power + r.power end
    totals.pollution = totals.pollution + r.pollution
  end
  return rows, totals
end

-- Modalità 1. demands = { {key, rate} }.
-- Ritorna { status, machines = {...}, raw = {[chiave] = /min}, excess = {[chiave] = /min} }
function P.solve_demand(model, demands, machine_idx)
  local target_keys, demand = {}, {}
  for _, d in ipairs(demands) do
    if d.key and d.rate and d.rate > 0 then
      if not demand[d.key] then target_keys[#target_keys + 1] = d.key end
      demand[d.key] = (demand[d.key] or 0) + d.rate
    end
  end
  if #target_keys == 0 then return { status = "empty" } end

  local exp = P.expand(model, target_keys, function() return false end, machine_idx)
  local nets, machines = add_recipe_columns(model, exp.recipes, machine_idx)
  local lp, objective = LP.new(), {}
  for _, key in ipairs(sorted_keys(exp.items)) do
    local coeffs = item_row(nets, exp.recipes, key)
    if exp.leaves[key] then
      coeffs["s:" .. key] = 1
      objective["s:" .. key] = -1
    end
    coeffs["e:" .. key] = -1
    objective["e:" .. key] = -1e-3
    lp:add(coeffs, "=", demand[key] or 0)
  end
  for _, rname in ipairs(exp.recipes) do objective["x:" .. rname] = -1e-6 end
  lp:maximize(objective)
  local res = lp:solve()
  if res.status ~= "optimal" then return { status = res.status } end

  local raw, excess = {}, {}
  for key in pairs(exp.items) do
    local s = res.values["s:" .. key] or 0
    local e = res.values["e:" .. key] or 0
    if s > 1e-6 then raw[key] = s end
    if e > 1e-6 then excess[key] = e end
  end
  local rows, totals = recipe_rows(model, exp.recipes, res.values, machines, nets, machine_idx)
  return { status = "optimal", rows = rows, totals = totals, raw = raw, excess = excess }
end

-- LP della modalità 2. outputs: nil -> massimizza lambda con i pesi;
-- tabella {[chiave] = pezzi/min} -> uscite fissate, minimizza le macchine.
local function supply_lp(model, exp, nets, target_keys, weights, rates, outputs)
  local lp, objective = LP.new(), {}
  local is_target = {}
  for i, k in ipairs(target_keys) do is_target[k] = i end
  for _, key in ipairs(sorted_keys(exp.items)) do
    local coeffs = item_row(nets, exp.recipes, key)
    if rates[key] then coeffs["u:" .. key] = 1 end
    coeffs["e:" .. key] = -1
    objective["e:" .. key] = -1e-6
    local rhs = 0
    if is_target[key] then
      if outputs then rhs = outputs[key] else coeffs.lambda = -weights[is_target[key]] end
    end
    lp:add(coeffs, "=", rhs)
  end
  for key, rate in pairs(rates) do
    if exp.items[key] then lp:add({ ["u:" .. key] = 1 }, "<=", rate) end
  end
  for _, rname in ipairs(exp.recipes) do
    objective["x:" .. rname] = outputs and -1 or -1e-6
  end
  if not outputs then objective.lambda = 1 end
  lp:maximize(objective)
  return lp:solve()
end

-- Modalità 2.
-- targets = { {key, pct} } (pct nil = automatica)
-- supply  = { entries = { {key, rate, origin} } }, già allineata con sync_supply.
-- Ritorna { status, targets = { {key, pct_requested, pct_achieved, exact, pieces} },
--           machines, usage = { {key, used, available, bottleneck} } }
-- Macchine intere: x intero (macchine installate) per ogni ricetta.
-- Le ricette che fanno i prodotti richiesti lavorano a piena velocità, quindi le
-- uscite sono fissate dall'impianto. Le ricette degli intermedi hanno un'attività
-- y <= x: rallentano quando il nastro a valle è pieno e non tolgono nulla agli
-- altri rami. Si massimizza la produzione totale meno 2 x lo scostamento (in
-- pezzi) dalle percentuali richieste: un pezzo in più conviene solo se sposta
-- poco il rapporto.
local INTEGER_DEVIATION_WEIGHT = 2
local INTEGER_MAX_NODES = 400

local function integer_lp(model, exp, nets, target_keys, weights, rates)
  local lp, objective = LP.new(), {}
  local is_target = {}
  for _, k in ipairs(target_keys) do is_target[k] = true end
  -- Variabile di attività: x per le ricette dei prodotti, y per gli intermedi.
  local activity = {}
  for _, rname in ipairs(exp.recipes) do
    local full = false
    for k in pairs(model.recipes[rname].products) do
      if is_target[k] then full = true end
    end
    activity[rname] = full and ("x:" .. rname) or ("y:" .. rname)
    if not full then lp:add({ ["y:" .. rname] = 1, ["x:" .. rname] = -1 }, "<=", 0) end
  end
  for _, key in ipairs(sorted_keys(exp.items)) do
    local coeffs = {}
    for _, rname in ipairs(exp.recipes) do
      local a = nets[rname][key]
      if a and a ~= 0 then coeffs[activity[rname]] = a end
    end
    if rates[key] then coeffs["u:" .. key] = 1 end
    if is_target[key] then
      coeffs["t:" .. key] = -1
    else
      coeffs["e:" .. key] = -1
      objective["e:" .. key] = -1e-3
    end
    lp:add(coeffs, "=", 0)
  end
  for key, rate in pairs(rates) do
    if exp.items[key] then lp:add({ ["u:" .. key] = 1 }, "<=", rate) end
  end
  for i, k in ipairs(target_keys) do
    objective["t:" .. k] = 1
    -- d_k >= |t_k - w_k * somma(t)|
    local above, below = { ["d:" .. k] = -1 }, { ["d:" .. k] = -1 }
    for _, j in ipairs(target_keys) do
      local c = (j == k and 1 or 0) - weights[i]
      above["t:" .. j] = c
      below["t:" .. j] = -c
    end
    lp:add(above, "<=", 0)
    lp:add(below, "<=", 0)
    objective["d:" .. k] = -INTEGER_DEVIATION_WEIGHT
  end
  local int_names = {}
  for _, rname in ipairs(exp.recipes) do
    objective["x:" .. rname] = -1e-3
    int_names[#int_names + 1] = "x:" .. rname
  end
  lp:maximize(objective)
  return lp:solve_integer(int_names, INTEGER_MAX_NODES)
end

function P.solve_supply(model, targets, supply, machine_idx, opts)
  opts = opts or {}
  local list = {}
  for _, t in ipairs(targets) do
    if t.key then list[#list + 1] = t end
  end
  if #list == 0 then return { status = "empty" } end

  local rates, user_set, pending = {}, {}, {}
  for _, e in ipairs(supply.entries) do
    if e.key then
      if not e.rate or e.rate <= 0 then pending[#pending + 1] = e.key
      else rates[e.key] = (rates[e.key] or 0) + e.rate end
      user_set[e.key] = true -- ogni voce con portata è una risorsa disponibile
    end
  end
  if #pending > 0 then return { status = "missing_rates", pending = pending } end

  local target_keys = {}
  for _, t in ipairs(list) do target_keys[#target_keys + 1] = t.key end
  local exp = P.expand_supply(model, target_keys, user_set, machine_idx)
  if #exp.unproducible > 0 then return { status = "unproducible", items = exp.unproducible } end
  for _, k in ipairs(exp.missing) do
    if not rates[k] then return { status = "missing_rates", pending = { k } } end
  end

  local pcts = P.effective_pcts(list)
  local weights = {}
  for i, p in ipairs(pcts) do weights[i] = p / 100 end
  local nets, machines = add_recipe_columns(model, exp.recipes, machine_idx)

  -- Fase 1: produzione continua massima nel rapporto esatto.
  local res = supply_lp(model, exp, nets, target_keys, weights, rates, nil)
  if res.status ~= "optimal" then return { status = res.status } end
  local lambda = res.values.lambda or 0

  local usage = {}
  for _, key in ipairs(sorted_keys(rates)) do
    if exp.items[key] then
      local used = res.values["u:" .. key] or 0
      usage[#usage + 1] = {
        key = key, used = used, available = rates[key],
        bottleneck = used >= rates[key] * (1 - 1e-6) and lambda > 0,
      }
    end
  end

  -- Fase 2: pezzi interi al minuto (o macchine intere), macchine ricalcolate
  -- sulle uscite scelte.
  local outputs, total, fixed, approx = {}, 0, nil, false
  if opts.integer then
    local ires
    ires, approx = integer_lp(model, exp, nets, target_keys, weights, rates)
    if not ires or ires.status ~= "optimal" then return { status = ires and ires.status or "infeasible" } end
    fixed = {}
    for _, rname in ipairs(exp.recipes) do fixed[rname] = ires.values["x:" .. rname] or 0 end
    for _, k in ipairs(target_keys) do
      local t = ires.values["t:" .. k] or 0
      if t < 1e-6 then t = 0 end
      outputs[k] = t
      total = total + t
    end
  else
    for i, k in ipairs(target_keys) do
      outputs[k] = math.floor(lambda * weights[i] + 1e-6)
      total = total + outputs[k]
    end
  end
  local res2 = supply_lp(model, exp, nets, target_keys, weights, rates, outputs)
  if res2.status ~= "optimal" then return { status = res2.status } end

  local out = {}
  for i, k in ipairs(target_keys) do
    out[i] = {
      key = k,
      pct_requested = pcts[i],
      exact = lambda * weights[i],
      pieces = outputs[k],
      pct_achieved = total > 0 and outputs[k] * 100 / total or 0,
    }
  end
  for _, u in ipairs(usage) do
    u.used_rounded = res2.values["u:" .. u.key] or 0
    if opts.integer then u.bottleneck = u.used_rounded >= u.available * (1 - 1e-6) and total > 0 end
  end

  local rows, totals = recipe_rows(model, exp.recipes, res2.values, machines, nets, machine_idx, fixed)
  return {
    status = "optimal", total = lambda, targets = out, rows = rows, totals = totals, usage = usage,
    integer = opts.integer or false, approx = approx,
  }
end

return P
