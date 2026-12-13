-- Modello del grafo bipartito item <-> ricette.
--
-- Gli item sono identificati da una chiave "tipo/nome" ("item/iron-plate",
-- "fluid/water"), che è anche il percorso dello sprite.
--
-- model = {
--   recipes   = { [nome] = { name, categories = {..}, energy, ingredients = {[chiave] = qtà},
--                            products = {[chiave] = qtà attesa} } },
--   producers = { [chiave] = { nome_ricetta, ... } },   -- produzione netta > 0
--   chosen    = { [chiave] = nome_ricetta },            -- ricetta usata per l'item
--   machines  = { [categoria] = { {name, speed, power, drain, pollution,
--                                  fuel, fuel_per_min}, ... } } -- per velocità
-- }
--
-- Macchine: power e drain in W, pollution in unità/min alla massima attività.
-- Le macchine a combustibile hanno fuel (chiave dell'item) e fuel_per_min: il
-- combustibile entra nei calcoli come un ingrediente vero.
--
-- Le funzioni pure (new, add_recipe, choose_defaults, net) non toccano l'API del
-- gioco e si testano fuori da Factorio; from_prototypes legge i prototipi 2.1.

local Model = {}

local EXCLUDED_CATEGORIES = { recycling = true, ["recycling-or-hand-crafting"] = true, parameters = true }
local EXCLUDED_SUBGROUPS = { ["fill-barrel"] = true, ["empty-barrel"] = true }

function Model.key(type, name)
  return (type or "item") .. "/" .. name
end

function Model.split(key)
  local type, name = key:match("^([^/]+)/(.+)$")
  return type, name
end

function Model.new()
  return { recipes = {}, producers = {}, chosen = {}, machines = {} }
end

function Model.add_machine(model, category, name, speed, info)
  local list = model.machines[category] or {}
  model.machines[category] = list
  local m = { name = name, speed = speed }
  for k, v in pairs(info or {}) do m[k] = v end
  list[#list + 1] = m
end

function Model.add_recipe(model, rec)
  model.recipes[rec.name] = rec
  for key, amount in pairs(rec.products) do
    if amount - (rec.ingredients[key] or 0) > 0 then
      local list = model.producers[key] or {}
      model.producers[key] = list
      list[#list + 1] = rec.name
    end
  end
end

-- Macchine che possono eseguire la ricetta, più lente per prime.
-- Ritorna la lista e una chiave stabile per ricordare la scelta dell'utente.
function Model.machines_for(model, rec)
  local seen, list = {}, {}
  for _, cat in ipairs(rec.categories) do
    for _, m in ipairs(model.machines[cat] or {}) do
      if not seen[m.name] then seen[m.name] = true; list[#list + 1] = m end
    end
  end
  table.sort(list, function(a, b)
    if a.speed ~= b.speed then return a.speed < b.speed end
    return a.name < b.name
  end)
  return list, table.concat(rec.categories, "|")
end

-- machine_idx: { [chiave categorie] = indice } scelto dall'utente (default 1).
function Model.machine_for(model, rec, machine_idx)
  local list, group = Model.machines_for(model, rec)
  if #list == 0 then return nil, group end
  local idx = (machine_idx and machine_idx[group]) or 1
  return list[(idx - 1) % #list + 1], group
end

-- Ingressi della ricetta con la macchina scelta: ingredienti più combustibile.
function Model.inputs(model, recipe_name, machine_idx)
  local rec = model.recipes[recipe_name]
  local inputs = {}
  for k in pairs(rec.ingredients) do inputs[k] = true end
  local machine = Model.machine_for(model, rec, machine_idx)
  if machine and machine.fuel then inputs[machine.fuel] = true end
  return inputs
end

-- Produzione netta per macchina al minuto: { [chiave] = qtà } (negativa = consumo),
-- combustibile compreso.
function Model.net(model, recipe_name, machine_idx)
  local rec = model.recipes[recipe_name]
  local machine = Model.machine_for(model, rec, machine_idx)
  local cpm = 60 * machine.speed / rec.energy
  local net = {}
  for k, a in pairs(rec.products) do net[k] = (net[k] or 0) + a * cpm end
  for k, a in pairs(rec.ingredients) do net[k] = (net[k] or 0) - a * cpm end
  if machine.fuel then net[machine.fuel] = (net[machine.fuel] or 0) - machine.fuel_per_min end
  return net, machine
end

-- Ricetta di default per ogni item: stesso nome dell'item, poi prodotto principale,
-- poi meno ingredienti, poi ordine alfabetico.
function Model.choose_defaults(model)
  for key, list in pairs(model.producers) do
    local _, item_name = Model.split(key)
    local function score(rname)
      local rec = model.recipes[rname]
      local s = 0
      if rname == item_name then s = s - 1000 end
      if rec.main_product == key then s = s - 100 end
      local n = 0
      for _ in pairs(rec.ingredients) do n = n + 1 end
      return s + n
    end
    table.sort(list, function(a, b)
      local sa, sb = score(a), score(b)
      if sa ~= sb then return sa < sb end
      return a < b
    end)
    if not model.chosen[key] then model.chosen[key] = list[1] end
  end
end

-- Quantità attesa di un prodotto (come util.product_amount del gioco).
local function product_amount(p)
  local amount = p.amount or (((p.amount_min or 0) + (p.amount_max or 0)) / 2)
  amount = amount + (p.extra_count_fraction or 0)
  amount = amount * (p.independent_probability or 1)
  local sp = p.shared_probability
  if type(sp) == "table" then
    amount = amount * ((sp.max or 1) - (sp.min or 0))
  elseif type(sp) == "number" then
    amount = amount * sp
  end
  return amount
end

-- Costruisce il modello dai prototipi del gioco (solo nella fase di controllo).
-- Combustibile di default per categoria: il carbone se c'è, altrimenti il primo
-- in ordine alfabetico.
local function default_fuels()
  local fuels = {}
  for name, it in pairs(prototypes.get_item_filtered({ { filter = "fuel" } })) do
    if not it.hidden and it.fuel_value and it.fuel_value > 0 then
      for _, cat in ipairs(it.fuel_categories or {}) do
        local cur = fuels[cat]
        if not cur or name == "coal" or (cur.name ~= "coal" and name < cur.name) then
          fuels[cat] = { name = name, key = Model.key("item", name), value = it.fuel_value,
                         emissions = it.fuel_emissions_multiplier or 1 }
        end
      end
    end
  end
  return fuels
end

local function machine_info(e, fuels)
  local power = (e.energy_usage or 0) * 60 -- J/tick -> W
  local info = { power = power, pollution = 0 }
  local elec, burner = e.electric_energy_source_prototype, e.burner_prototype
  if elec then
    info.drain = (elec.drain or 0) * 60
    info.pollution = ((elec.emissions_per_joule or {}).pollution or 0) * power * 60
  elseif burner then
    local cats = burner.fuel_categories or {}
    local fuel = cats.chemical and fuels.chemical
    if not fuel then
      for cat in pairs(cats) do
        if fuels[cat] then fuel = fuels[cat]; break end
      end
    end
    local effectivity = burner.effectivity or 1
    if fuel and power > 0 then
      info.fuel = fuel.key
      info.fuel_per_min = power * 60 / (fuel.value * effectivity)
    end
    info.pollution = ((burner.emissions_per_joule or {}).pollution or 0) * power * 60
      * (fuel and fuel.emissions or 1)
  end
  return info
end

function Model.from_prototypes()
  local model = Model.new()
  local fuels = default_fuels()

  for name, e in pairs(prototypes.get_entity_filtered({ { filter = "crafting-machine" } })) do
    local placeable = e.items_to_place_this and #e.items_to_place_this > 0
    if not e.hidden and placeable then
      local speed = e.get_crafting_speed()
      local info = machine_info(e, fuels)
      for cat in pairs(e.crafting_categories or {}) do
        Model.add_machine(model, cat, name, speed, info)
      end
    end
  end

  for name, r in pairs(prototypes.recipe) do
    local ok = not r.hidden and not r.parameter and r.energy and r.energy > 0
      and not (r.subgroup and EXCLUDED_SUBGROUPS[r.subgroup.name])
    local cats = {}
    if ok then
      for _, cat in ipairs(r.categories or {}) do
        if EXCLUDED_CATEGORIES[cat] then ok = false; break end
        cats[#cats + 1] = cat
      end
    end
    if ok then
      local rec = { name = name, categories = cats, energy = r.energy, ingredients = {}, products = {},
                    emissions_multiplier = r.emissions_multiplier or 1 }
      for _, i in pairs(r.ingredients) do
        local k = Model.key(i.type, i.name)
        rec.ingredients[k] = (rec.ingredients[k] or 0) + i.amount
      end
      for _, p in pairs(r.products) do
        if p.type == "item" or p.type == "fluid" then
          local k = Model.key(p.type, p.name)
          rec.products[k] = (rec.products[k] or 0) + product_amount(p)
        end
      end
      if r.main_product then rec.main_product = Model.key(r.main_product.type, r.main_product.name) end
      if #Model.machines_for(model, rec) > 0 and next(rec.products) then
        Model.add_recipe(model, rec)
      end
    end
  end

  Model.choose_defaults(model)
  return model
end

return Model
