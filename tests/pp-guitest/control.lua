-- Collaudo della GUI di precise-planner: stesso codice, eventi simulati.
local Gui = require("__precise-planner__.scripts.gui")
local Model = require("__precise-planner__.scripts.model")

local function find(el, pred)
  if pred(el) then return el end
  for _, c in pairs(el.children) do
    local r = find(c, pred)
    if r then return r end
  end
end

local function by_tags(p, want)
  local root = p.gui.screen.pp_main
  return find(root, function(e)
    local t = e.tags
    for k, v in pairs(want) do if t[k] ~= v then return false end end
    return true
  end)
end

local function elem(p, list, index, name, type)
  local el = by_tags(p, { pp = "elem", list = list, index = index })
  assert(el, "chooser mancante " .. list .. " " .. index)
  el.elem_value = { type = type or "item", name = name }
  Gui.on_elem_changed({ element = el, player_index = p.index })
end

local function text(p, list, index, value)
  local el = by_tags(p, { pp = "rate", list = list, index = index })
  assert(el, "campo mancante " .. list .. " " .. index)
  el.text = value
  Gui.on_text_changed({ element = el, player_index = p.index })
  Gui.on_confirmed({ element = el, player_index = p.index })
end

local function click(p, tags)
  local el = by_tags(p, tags)
  assert(el, "pulsante mancante " .. serpent.line(tags))
  Gui.on_click({ element = el, player_index = p.index })
end

local function tab(p, i)
  local el = by_tags(p, { pp = "tabs" })
  el.selected_tab_index = i
  Gui.on_tab_changed({ element = el, player_index = p.index })
end

local function rows_pane(p)
  return find(p.gui.screen.pp_main.pp_tabs.pp_demand, function(e) return e.name == "pp_rows" end)
end

local function shot(p, name)
  game.take_screenshot({ player = p, show_gui = true, path = "ppgui/" .. name .. ".png",
    resolution = { 1600, 1000 }, zoom = 1, daytime = 0 })
  log("PPGUI shot " .. name)
end

local steps = {
  function(p)
    local m = Model.from_prototypes()
    log("PPGUI crafting=" .. serpent.line(m.machines.crafting))
    log("PPGUI smelting=" .. serpent.line(m.machines.smelting))
    -- Stato salvato da una versione vecchia: risultato con "machines" e senza "rows".
    storage.players = { [p.index] = { tab = 1, machine_idx = {},
      demand = { targets = { { key = "item/iron-gear-wheel", rate = 60 } },
                 result = { status = "optimal", machines = {}, raw = {}, excess = {} } },
      supply = { targets = {}, entries = {} } } }
    Gui.open(p)
    log("PPGUI stato vecchio ok, risultato=" .. tostring(storage.players[p.index].demand.result))
    Gui.toggle(p); storage.players = {}
    Gui.open(p); tab(p, 2)
  end,
  function(p)
    elem(p, "supply_targets", 1, "automation-science-pack")
    elem(p, "supply_targets", 2, "iron-gear-wheel")
    shot(p, "1-ferro-rame-mancanti")
  end,
  function(p)
    text(p, "supply_entries", 1, "400")
    click(p, { pp = "calc", mode = "supply" })
    shot(p, "2-risorse-50-50")
  end,
  function(p)
    text(p, "supply_entries", 2, "900")
    text(p, "supply_targets", 1, "70")
    click(p, { pp = "calc", mode = "supply" })
    shot(p, "3-risorse-70-30")
  end,
  function(p)
    click(p, { pp = "cycle_machine", group = "crafting" })
    shot(p, "4-assembler2")
  end,
  function(p)
    text(p, "supply_entries", 1, "200")
    local box = by_tags(p, { pp = "integer" })
    box.state = true
    Gui.on_checked({ element = box, player_index = p.index })
    click(p, { pp = "calc", mode = "supply" })
    shot(p, "4b-intere-rame200")
  end,
  function(p)
    elem(p, "supply_targets", 2, "logistic-science-pack")
    text(p, "supply_targets", 1, "")
    text(p, "supply_entries", 1, "960")
    text(p, "supply_entries", 2, "960")
    local prof = helpers.create_profiler()
    click(p, { pp = "calc", mode = "supply" })
    prof.stop()
    log({ "", "PPGUI tempo intere rosse+verdi: ", prof })
    shot(p, "4c-intere-rosse-verdi")
  end,
  function(p)
    tab(p, 1)
    elem(p, "demand", 1, "processing-unit")
    text(p, "demand", 1, "10")
    elem(p, "demand", 2, "plastic-bar")
    text(p, "demand", 2, "60")
    elem(p, "demand", 3, "inserter")
    text(p, "demand", 3, "30")
    elem(p, "demand", 4, "transport-belt")
    text(p, "demand", 4, "60")
    elem(p, "demand", 5, "electronic-circuit")
    text(p, "demand", 5, "45")
    click(p, { pp = "calc", mode = "demand" })
    shot(p, "5-domanda")
  end,
  function(p)
    rows_pane(p).scroll_to_bottom()
  end,
  function(p) shot(p, "6-fondo") end,
  function(p)
    local n = #storage.players[p.index].demand.result.rows
    click(p, { pp = "cycle_machine", mode = "demand", row = n })
  end,
  function(p) shot(p, "7-dopo-cambio-macchina") end,
  function(p)
    rows_pane(p).scroll_to_bottom()
  end,
  function(p) Gui.refresh(p, "demand") end,
  function(p) shot(p, "8-refresh-senza-focus") end,
  function(p) log("PPGUI done") end,
}

script.on_event(defines.events.on_tick, function(e)
  if e.tick < 60 or e.tick % 30 ~= 0 then return end
  local i = (e.tick - 60) / 30 + 1
  local step = steps[i]
  local p = game.players[1]
  if step and p then
    local ok, err = pcall(step, p)
    if not ok then log("PPGUI ERROR step " .. i .. ": " .. tostring(err)) end
  end
end)
