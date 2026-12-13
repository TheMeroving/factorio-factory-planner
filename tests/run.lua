-- Test della logica fuori dal gioco. Dalla cartella del mod:
--   luajit tests/run.lua      (oppure lua5.2 tests/run.lua)
package.path = "./?.lua;" .. package.path

local LP = require("scripts.lp")
local Model = require("scripts.model")
local P = require("scripts.planner")

local passed, failed = 0, 0
local function check(name, cond, detail)
  if cond then passed = passed + 1
  else failed = failed + 1; print("FALLITO: " .. name .. (detail and ("  -> " .. detail) or "")) end
end
local function near(a, b, tol) return a and math.abs(a - b) <= (tol or 1e-6) * math.max(1, math.abs(b)) end
local function list_str(t) return table.concat(t, ",") end

-- Modello di prova: catena ferro/rame del gioco base.
local function fixture()
  local m = Model.new()
  Model.add_machine(m, "crafting", "assembling-machine-1", 0.5, { power = 75000, drain = 2500, pollution = 4 })
  Model.add_machine(m, "crafting", "assembling-machine-2", 0.75, { power = 150000, drain = 5000, pollution = 3 })
  -- 90 kW a carbone (4 MJ): 1.35 carbone/min per fornace
  Model.add_machine(m, "smelting", "stone-furnace", 1,
    { power = 90000, pollution = 2, fuel = "item/coal", fuel_per_min = 90000 * 60 / 4e6 })
  local function r(name, cat, energy, ing, prod)
    local rec = { name = name, categories = { cat }, energy = energy, ingredients = {}, products = {} }
    for k, v in pairs(ing) do rec.ingredients["item/" .. k] = v end
    for k, v in pairs(prod) do rec.products["item/" .. k] = v end
    Model.add_recipe(m, rec)
  end
  r("iron-plate", "smelting", 3.2, { ["iron-ore"] = 1 }, { ["iron-plate"] = 1 })
  r("copper-plate", "smelting", 3.2, { ["copper-ore"] = 1 }, { ["copper-plate"] = 1 })
  r("iron-gear-wheel", "crafting", 0.5, { ["iron-plate"] = 2 }, { ["iron-gear-wheel"] = 1 })
  r("automation-science-pack", "crafting", 5, { ["copper-plate"] = 1, ["iron-gear-wheel"] = 1 }, { ["automation-science-pack"] = 1 })
  r("copper-cable", "crafting", 0.5, { ["copper-plate"] = 1 }, { ["copper-cable"] = 2 })
  r("electronic-circuit", "crafting", 0.5, { ["iron-plate"] = 1, ["copper-cable"] = 3 }, { ["electronic-circuit"] = 1 })
  r("inserter", "crafting", 0.5, { ["electronic-circuit"] = 1, ["iron-gear-wheel"] = 1, ["iron-plate"] = 1 }, { inserter = 1 })
  Model.choose_defaults(m)
  return m
end

local AM2 = { crafting = 2 }
local function machines_by_recipe(res)
  local t = {}
  for _, m in ipairs(res.rows or {}) do t[m.recipe] = m.count end
  return t
end
local function target(res, key)
  for _, t in ipairs(res.targets) do if t.key == key then return t end end
end
local function usage(res, key)
  for _, u in ipairs(res.usage) do if u.key == key then return u end end
end

-- LP di base
do
  local lp = LP.new()
  lp:add({ x = 1, y = 1 }, "<=", 4)
  lp:add({ x = 1, y = 3 }, "<=", 6)
  lp:maximize({ x = 3, y = 2 })
  local res = lp:solve()
  check("lp ottimo", res.status == "optimal" and near(res.value, 12), res.status .. " " .. tostring(res.value))

  lp = LP.new(); lp:add({ x = 1 }, ">=", 5); lp:add({ x = 1 }, "<=", 3); lp:maximize({ x = 1 })
  check("lp non ammissibile", lp:solve().status == "infeasible")

  lp = LP.new(); lp:add({ x = 1, y = -1 }, "<=", 1); lp:maximize({ x = 1 })
  check("lp illimitato", lp:solve().status == "unbounded")

  lp = LP.new(); lp:add({ x = 1, y = 1 }, "=", 10); lp:add({ x = 1 }, ">=", 3); lp:maximize({ y = 1 })
  res = lp:solve()
  check("lp uguaglianze", near(res.values.y, 7), tostring(res.values and res.values.y))
end

local m = fixture()
local IRON, COPPER = "item/iron-plate", "item/copper-plate"
local GEAR, RED = "item/iron-gear-wheel", "item/automation-science-pack"
local CIRCUIT, INSERTER = "item/electronic-circuit", "item/inserter"

-- Frontiera
do
  local b = P.buildable(m, { [IRON] = true })
  check("ingranaggio costruibile dal ferro", b[GEAR])
  check("fiala non costruibile dal solo ferro", not b[RED])
  check("rame non costruibile dal ferro", not b[COPPER])

  local exp = P.expand_supply(m, { RED }, { [IRON] = true })
  check("fiale: manca la lastra di rame", list_str(exp.missing) == COPPER, list_str(exp.missing))

  exp = P.expand_supply(m, { INSERTER }, { [IRON] = true })
  check("inseritore: si propone il circuito, non il cavo", list_str(exp.missing) == CIRCUIT, list_str(exp.missing))

  exp = P.expand_supply(m, { INSERTER }, { [IRON] = true, [COPPER] = true })
  check("inseritore con ferro e rame: niente di mancante", #exp.missing == 0, list_str(exp.missing))
end

-- Allineamento della lista risorse
do
  local supply = { entries = { { key = IRON, rate = 900, origin = "user" } } }
  P.sync_supply(m, { INSERTER }, supply)
  check("aggiunto circuito ??", #supply.entries == 2 and supply.entries[2].key == CIRCUIT
    and supply.entries[2].origin == "auto" and supply.entries[2].rate == nil)

  supply.entries[#supply.entries + 1] = { key = COPPER, rate = 400, origin = "user" }
  P.sync_supply(m, { INSERTER }, supply)
  local keys = {}
  for _, e in ipairs(supply.entries) do keys[#keys + 1] = e.key end
  check("circuito ?? rimosso quando arriva il rame", list_str(keys) == IRON .. "," .. COPPER, list_str(keys))

  -- Voce auto con portata: conta come risorsa disponibile e resta.
  supply = { entries = { { key = IRON, rate = 900, origin = "user" } } }
  P.sync_supply(m, { INSERTER }, supply)
  supply.entries[2].rate = 50
  supply.entries[#supply.entries + 1] = { key = COPPER, rate = 400, origin = "user" }
  P.sync_supply(m, { INSERTER }, supply)
  check("circuito con portata resta anche col rame", #supply.entries == 3 and supply.entries[3].key == CIRCUIT
    and supply.entries[3].rate == 50)

  -- Tolto il rame il circuito resta con la sua portata.
  table.remove(supply.entries, 2)
  P.sync_supply(m, { INSERTER }, supply)
  check("portata del circuito ricordata", supply.entries[2].key == CIRCUIT and supply.entries[2].rate == 50)

  -- Il caso trovato nel gioco: ferro e rame auto con portata, poi cambia il prodotto.
  supply = { entries = {} }
  P.sync_supply(m, { RED, GEAR }, supply)
  for _, e in ipairs(supply.entries) do e.rate = 900 end
  P.sync_supply(m, { RED, INSERTER }, supply)
  keys = {}
  for _, e in ipairs(supply.entries) do keys[#keys + 1] = e.key end
  check("auto con portata: cambiando prodotto non chiede gli intermedi", list_str(keys) == COPPER .. "," .. IRON, list_str(keys))
end

-- Percentuali automatiche
do
  local p = P.effective_pcts({ {}, {} })
  check("auto 50/50", near(p[1], 50) and near(p[2], 50))
  p = P.effective_pcts({ { pct = 70 }, {} })
  check("70 + auto = 70/30", near(p[1], 70) and near(p[2], 30))
  p = P.effective_pcts({ { pct = 60 }, { pct = 60 } })
  check("somma > 100 normalizzata", near(p[1], 50))
end

-- Modalità 2: 900 ferro + 400 rame, Assembler 2
local function supply_of(iron, copper)
  return { entries = { { key = IRON, rate = iron, origin = "user" }, { key = COPPER, rate = copper, origin = "user" } } }
end
do
  local res = P.solve_supply(m, { { key = RED }, { key = GEAR } }, supply_of(900, 400), AM2)
  check("50/50 ottimo", res.status == "optimal", res.status)
  local mc = machines_by_recipe(res)
  check("50/50: 225 fiale", target(res, RED).pieces == 225, tostring(target(res, RED).pieces))
  check("50/50: 225 ingranaggi", target(res, GEAR).pieces == 225)
  check("50/50: 25 macchine fiale", near(mc["automation-science-pack"], 25), tostring(mc["automation-science-pack"]))
  check("50/50: 5 macchine ingranaggi", near(mc["iron-gear-wheel"], 5), tostring(mc["iron-gear-wheel"]))
  check("50/50: collo di bottiglia ferro", usage(res, IRON).bottleneck and not usage(res, COPPER).bottleneck)

  res = P.solve_supply(m, { { key = RED, pct = 70 }, { key = GEAR, pct = 30 } }, supply_of(900, 400), AM2)
  mc = machines_by_recipe(res)
  check("70/30: 315 fiale", target(res, RED).pieces == 315, tostring(target(res, RED).pieces))
  check("70/30: 135 ingranaggi", target(res, GEAR).pieces == 135)
  check("70/30: 35 macchine fiale", near(mc["automation-science-pack"], 35))
  check("70/30: 5 macchine ingranaggi", near(mc["iron-gear-wheel"], 5))

  res = P.solve_supply(m, { { key = RED, pct = 70 }, { key = GEAR, pct = 30 } }, supply_of(900, 200), AM2)
  check("rame 200: fiale 200", target(res, RED).pieces == 200, tostring(target(res, RED).pieces))
  check("rame 200: ingranaggi 85 (85.71 arrotondato)", target(res, GEAR).pieces == 85, tostring(target(res, GEAR).pieces))
  check("rame 200: collo di bottiglia rame", usage(res, COPPER).bottleneck and not usage(res, IRON).bottleneck)
  check("rame 200: percentuale ottenuta ~70.2", near(target(res, RED).pct_achieved, 200 * 100 / 285, 1e-9))

  local partial = { entries = { { key = IRON, rate = 900, origin = "user" } } }
  P.sync_supply(m, { RED, GEAR }, partial)
  res = P.solve_supply(m, { { key = RED }, { key = GEAR } }, partial, AM2)
  check("senza portata del rame il calcolo si blocca", res.status == "missing_rates" and res.pending[1] == COPPER, res.status)
end

-- Branch-and-bound
do
  local lp = LP.new()
  lp:add({ x = 2, y = 2 }, "<=", 7)
  lp:maximize({ x = 1, y = 1 })
  local res = lp:solve_integer({ "x", "y" })
  check("bb: x+y intero massimo 3", res and near(res.value, 3), res and tostring(res.value))
  lp = LP.new()
  lp:add({ x = 5, y = 3 }, "<=", 17)
  lp:add({ x = 1 }, "<=", 2.5)
  lp:maximize({ x = 3, y = 2 })
  res = lp:solve_integer({ "x", "y" })
  -- interi ammessi: (2,2) -> 10, (1,4) -> 11, (0,5) -> 10
  check("bb: ottimo intero (1,4)", near(res.values.x, 1) and near(res.values.y, 4), res.values.x .. "," .. res.values.y)
end

-- Modalità 2, macchine intere
local function machines_ceil(res)
  local t = {}
  for _, r in ipairs(res.rows) do t[r.recipe] = r.count_ceil end
  return t
end
do
  local tg = { { key = RED, pct = 70 }, { key = GEAR } }
  local res = P.solve_supply(m, tg, supply_of(900, 400), AM2, { integer = true })
  local mc = machines_ceil(res)
  check("intere 70/30 rame 400: 315/135", near(target(res, RED).pieces, 315) and near(target(res, GEAR).pieces, 135),
    target(res, RED).pieces .. "/" .. target(res, GEAR).pieces)
  check("intere 70/30 rame 400: 35 + 5 macchine", mc["automation-science-pack"] == 35 and mc["iron-gear-wheel"] == 5)

  -- Continuo: 200 fiale (22.2 macchine) e 85 ingranaggi. Con macchine intere il
  -- rapporto esatto 70/30 richiede fiale = 7 x macchine ingranaggi: 21 + 3 macchine.
  res = P.solve_supply(m, tg, supply_of(900, 200), AM2, { integer = true })
  mc = machines_ceil(res)
  check("intere 70/30 rame 200: 189 fiale e 81 ingranaggi",
    near(target(res, RED).pieces, 189) and near(target(res, GEAR).pieces, 81),
    target(res, RED).pieces .. "/" .. target(res, GEAR).pieces)
  check("intere 70/30 rame 200: 21 + 3 macchine", mc["automation-science-pack"] == 21 and mc["iron-gear-wheel"] == 3,
    tostring(mc["automation-science-pack"]) .. "+" .. tostring(mc["iron-gear-wheel"]))
  check("intere 70/30 rame 200: percentuale esatta", near(target(res, RED).pct_achieved, 70))
  local all_full = true
  for _, r in ipairs(res.rows) do if not near(r.utilization, 1) then all_full = false end end
  check("intere: tutte le macchine al 100%", all_full)
  check("intere: risultato non approssimato", not res.approx)
end

-- Macchine intere con intermedi: gli intermedi possono rallentare.
-- Una macchina di inseritori fa 90/min, una di fiale 9/min: il 50/50 esatto a
-- macchine intere è 90 + 90 (10 + 1 macchine); 180 + 180 richiederebbe 1080 ferro.
-- Il continuo arriva a 150 + 150 usando 1.67 macchine di inseritori.
do
  local tg = { { key = RED }, { key = INSERTER } }
  local int = P.solve_supply(m, tg, supply_of(900, 400), AM2, { integer = true })
  local mc = machines_ceil(int)
  check("intere con intermedi: 90 fiale e 90 inseritori",
    near(target(int, RED).pieces, 90) and near(target(int, INSERTER).pieces, 90),
    target(int, RED).pieces .. "/" .. target(int, INSERTER).pieces)
  check("intere con intermedi: 10 + 1 macchine dei prodotti",
    mc["automation-science-pack"] == 10 and mc["inserter"] == 1)
  local ok, slowed = true, false
  for _, r in ipairs(int.rows) do
    if r.recipe == "automation-science-pack" or r.recipe == "inserter" then
      if not near(r.utilization, 1) then ok = false end
    elseif r.utilization < 1 - 1e-6 then
      slowed = true
    end
  end
  check("intere con intermedi: macchine dei prodotti al 100%", ok)
  check("intere con intermedi: qualche intermedio rallenta", slowed)
end

-- Modalità 1: 60 fiale/min + 30 ingranaggi/min
do
  local res = P.solve_demand(m, { { key = RED, rate = 60 }, { key = GEAR, rate = 30 } }, AM2)
  check("domanda ottimo", res.status == "optimal", res.status)
  local mc = machines_by_recipe(res)
  check("domanda: 6.667 macchine fiale", near(mc["automation-science-pack"], 60 / 9))
  check("domanda: 1 macchina ingranaggi (90/min, nodo condiviso)", near(mc["iron-gear-wheel"], 1))
  check("domanda: 9.6 fornaci ferro", near(mc["iron-plate"], 180 / 18.75))
  check("domanda: 180 minerale di ferro", near(res.raw["item/iron-ore"], 180))
  check("domanda: 60 minerale di rame", near(res.raw["item/copper-ore"], 60))
  check("domanda: nessuna eccedenza", next(res.excess) == nil)
  -- 12.8 fornaci (9.6 ferro + 3.2 rame) x 1.35 carbone/min
  check("domanda: carbone come ingrediente vero", near(res.raw["item/coal"], 12.8 * 1.35), tostring(res.raw["item/coal"]))

  local order = {}
  for _, r in ipairs(res.rows) do order[#order + 1] = r.recipe end
  check("righe dai prodotti alle materie prime",
    list_str(order) == "automation-science-pack,iron-gear-wheel,copper-plate,iron-plate", list_str(order))

  local furnace
  for _, r in ipairs(res.rows) do if r.recipe == "iron-plate" then furnace = r end end
  local fuel_flag = false
  for _, e in ipairs(furnace.ingredients) do if e.key == "item/coal" then fuel_flag = e.fuel end end
  check("riga fornace: carbone segnato come combustibile", fuel_flag and furnace.burner)
  check("riga fornace: 10 fornaci al 96%", furnace.count_ceil == 10 and near(furnace.utilization, 0.96))
  check("riga fornace: prodotto 180 ferro/min", furnace.products[1].key == IRON and near(furnace.products[1].rate, 180))

  -- AM2: 6.667 fiale + 1 ingranaggi; potenza 150 kW x 7.667 + drain 5 kW x 8 macchine
  check("potenza totale solo elettrica", near(res.totals.power, 150000 * (60 / 9 + 1) + 5000 * 8), tostring(res.totals.power))
  check("macchine totali", res.totals.machines == 7 + 1 + 10 + 4, tostring(res.totals.machines))
end

-- Modalità 2 con minerale: il carbone delle fornaci viene chiesto con ??
do
  local supply = { entries = { { key = "item/iron-ore", rate = 600, origin = "user" } } }
  local exp = P.sync_supply(m, { GEAR }, supply, AM2)
  check("minerale: si chiede il carbone, non la lastra", #supply.entries == 2
    and supply.entries[2].key == "item/coal" and supply.entries[2].origin == "auto", list_str(exp.missing))
  supply.entries[2].rate = 27  -- basta per 20 fornaci
  local res = P.solve_supply(m, { { key = GEAR } }, supply, AM2)
  -- 600 minerale -> 600 lastre (32 fornaci, 43.2 carbone) ma il carbone limita: 27/1.35 = 20 fornaci = 375 lastre
  check("minerale: collo di bottiglia carbone", usage(res, "item/coal").bottleneck and not usage(res, "item/iron-ore").bottleneck)
  check("minerale: 187 ingranaggi", target(res, GEAR).pieces == 187, tostring(target(res, GEAR).pieces))
end

print(string.format("%d superati, %d falliti", passed, failed))
if failed > 0 then os.exit(1) end
