-- Interfaccia: finestra con due schede (Domanda, Risorse). Ogni scheda ha tre
-- sezioni, ognuna con il proprio scorrimento:
--   in alto   dati di ingresso, disposti a griglia orizzontale
--   in basso  sommario (a sinistra) e tabella delle macchine (a destra), con
--             l'intestazione fuori dall'area che scorre
-- Finestra, sezioni e pannelli scorrevoli si creano una volta sola; a ogni
-- modifica si ricostruisce solo il loro contenuto, così lo scorrimento resta.
-- La digitazione nei campi numerici aggiorna solo lo stato, senza ricostruire,
-- per non perdere il focus.

local Model = require("scripts.model")
local P = require("scripts.planner")

local Gui = {}
local model_cache

-- Dimensioni fisse (pixel a scala 1).
local INPUTS_HEIGHT = 190
local LOWER_HEIGHT = 400
local SUMMARY_WIDTH = 330
local ENTRY_COLUMNS = 4
-- Colonne della tabella macchine: intestazione e righe usano le stesse larghezze.
local COLUMNS = {
  { key = "machine", width = 44 },
  { key = "count", width = 96, caption = "col-count" },
  { key = "products", width = 126, caption = "col-products" },
  { key = "ingredients", width = 210, caption = "col-ingredients" },
  { key = "power", width = 118, caption = "col-power" },
  { key = "pollution", width = 88, caption = "col-pollution" },
}
local CELL_SPACING = 8

function Gui.reset_model() model_cache = nil end

local function get_model()
  if not model_cache then model_cache = Model.from_prototypes() end
  return model_cache
end

-- Formato dei risultati salvati. Va aumentato quando cambia la struttura dei
-- risultati di P.solve_demand / P.solve_supply: i risultati vecchi si scartano
-- (gli input restano) e si ricalcolano con Calcola.
local RESULT_FORMAT = 2

local function state(player_index)
  storage.players = storage.players or {}
  local s = storage.players[player_index]
  if not s then
    s = {
      tab = 1,
      machine_idx = {},
      demand = { targets = {} },
      supply = { targets = {}, entries = {}, auto_rates = {} },
    }
    storage.players[player_index] = s
  end
  s.machine_idx = s.machine_idx or {}
  s.demand = s.demand or { targets = {} }
  s.supply = s.supply or { targets = {}, entries = {} }
  s.supply.auto_rates = s.supply.auto_rates or {}
  if s.result_format ~= RESULT_FORMAT then
    s.demand.result, s.supply.result = nil, nil
    s.result_format = RESULT_FORMAT
  end
  return s
end

local function fmt(x)
  if not x then return "" end
  local s = string.format("%.2f", x):gsub("%.?0+$", "")
  return s
end

local function fmt1(x)
  local s = string.format("%.1f", x):gsub("%.0$", "")
  return s
end

local function fmt_power(w)
  if w >= 1e9 then return fmt1(w / 1e9) .. " GW" end
  if w >= 1e6 then return fmt1(w / 1e6) .. " MW" end
  return fmt1(w / 1e3) .. " kW"
end

local function signal_of(key)
  if not key then return nil end
  local type, name = Model.split(key)
  return { type = type, name = name }
end

local function key_of_signal(sig)
  if not sig or not sig.name then return nil end
  local type = sig.type or "item"
  if type ~= "item" and type ~= "fluid" then return nil end
  return Model.key(type, sig.name)
end

local function target_keys(list)
  local keys = {}
  for _, t in ipairs(list) do keys[#keys + 1] = t.key end
  return keys
end

local function find_by_tags(el, want)
  local tags = el.tags
  local match = true
  for k, v in pairs(want) do
    if tags[k] ~= v then match = false; break end
  end
  if match then return el end
  for _, child in pairs(el.children) do
    local found = find_by_tags(child, want)
    if found then return found end
  end
end

local function find_by_name(el, name)
  if el.name == name then return el end
  for _, child in pairs(el.children) do
    local found = find_by_name(child, name)
    if found then return found end
  end
end

-- Componenti --------------------------------------------------------------

local function chooser(parent, key, tags)
  return parent.add({ type = "choose-elem-button", elem_type = "signal", signal = signal_of(key), tags = tags })
end

local function number_field(parent, value, tags)
  local f = parent.add({
    type = "textfield", text = fmt(value), numeric = true, allow_decimal = true,
    allow_negative = false, lose_focus_on_confirm = true, tags = tags,
  })
  f.style.width = 70
  return f
end

local function remove_button(parent, tags)
  return parent.add({ type = "sprite-button", sprite = "utility/close", style = "tool_button_red", tags = tags })
end

-- Sezione con titolo e pannello scorrevole a dimensione fissa.
local function section(parent, caption, pane_name, width, height)
  local frame = parent.add({ type = "frame", style = "inside_shallow_frame", direction = "vertical" })
  local sub = frame.add({ type = "frame", style = "subheader_frame" })
  sub.style.horizontally_stretchable = true
  sub.add({ type = "label", caption = caption, style = "subheader_caption_label" })
  local pane = frame.add({ type = "scroll-pane", name = pane_name, style = "naked_scroll_pane", direction = "vertical" })
  pane.style.padding = 8
  pane.horizontal_scroll_policy = "never"
  pane.vertical_scroll_policy = "auto"
  if width then pane.style.width = width end
  pane.style.height = height
  return frame, pane
end

-- Griglia orizzontale di voci: ogni voce è [selettore][campo][unità][x].
local function entry_grid(parent)
  local t = parent.add({ type = "table", column_count = ENTRY_COLUMNS })
  t.style.horizontal_spacing = 24
  t.style.vertical_spacing = 4
  return t
end

local function entry_cell(grid)
  local f = grid.add({ type = "flow", direction = "horizontal" })
  f.style.vertical_align = "center"
  f.style.horizontal_spacing = 4
  return f
end

local function group_title(parent, caption)
  local l = parent.add({ type = "label", caption = caption, style = "caption_label" })
  l.style.top_margin = 2
  return l
end

-- Icona con quantità al minuto (numero sull'icona, valore esatto nel tooltip).
local function flow_button(parent, e, style)
  local type, name = Model.split(e.key)
  parent.add({
    type = "sprite-button", sprite = e.key, style = style or "slot_button",
    number = e.rate, elem_tooltip = { type = type, name = name },
    tooltip = e.fuel and { "pp.fuel-tooltip", fmt(e.rate) } or { "pp.per-minute", fmt(e.rate) },
  })
end

local function icons_cell(parent, list, columns)
  local f = parent.add({ type = "table", column_count = columns })
  f.style.horizontal_spacing = 0
  f.style.vertical_spacing = 0
  for _, e in ipairs(list) do
    flow_button(f, e, e.fuel and "yellow_slot_button" or nil)
  end
end

-- Riga della tabella: celle a larghezza fissa, identiche per intestazione e righe.
local function table_row(parent)
  local row = parent.add({ type = "flow", direction = "horizontal" })
  row.style.horizontal_spacing = CELL_SPACING
  row.style.vertical_align = "center"
  local cells = {}
  for _, col in ipairs(COLUMNS) do
    local c = row.add({ type = "flow", direction = "horizontal" })
    c.style.width = col.width
    c.style.vertical_align = "center"
    cells[col.key] = c
  end
  return cells
end

local function table_width()
  local w = 0
  for _, col in ipairs(COLUMNS) do w = w + col.width end
  return w + CELL_SPACING * (#COLUMNS - 1) + 16 + 12 -- padding + barra di scorrimento
end

local function build_header(parent)
  local cells = table_row(parent)
  for _, col in ipairs(COLUMNS) do
    if col.caption then
      cells[col.key].add({ type = "label", caption = { "pp." .. col.caption }, style = "caption_label" })
    end
  end
end

local function build_rows(pane, res, mode)
  if not res or res.status ~= "optimal" or not res.rows then
    pane.add({ type = "label", caption = { "pp.no-results" } })
    return
  end
  for i, r in ipairs(res.rows) do
    if i > 1 then pane.add({ type = "line" }) end
    local c = table_row(pane)
    c.machine.add({
      type = "sprite-button", sprite = "entity/" .. r.machine, style = "slot_button",
      number = r.count_ceil, elem_tooltip = { type = "entity", name = r.machine },
      tooltip = { "pp.cycle-machine" }, tags = { pp = "cycle_machine", group = r.group, mode = mode, row = i },
    })
    c.count.add({ type = "label", caption = { "pp.count-cell", fmt(r.count), math.floor(r.utilization * 100 + 0.5) } })
    icons_cell(c.products, r.products, 3)
    icons_cell(c.ingredients, r.ingredients, 5)
    c.power.add({ type = "label", caption = r.burner and { "pp.burner-power", fmt_power(r.power) } or fmt_power(r.power) })
    c.pollution.add({ type = "label", caption = fmt1(r.pollution) })
  end
end

local function summary_line(parent, caption, value)
  local f = parent.add({ type = "flow", direction = "horizontal" })
  f.add({ type = "label", caption = caption, style = "caption_label" })
  f.add({ type = "label", caption = value })
end

local function totals_summary(parent, totals)
  summary_line(parent, { "pp.sum-machines" }, tostring(totals.machines))
  summary_line(parent, { "pp.sum-power" }, fmt_power(totals.power))
  summary_line(parent, { "pp.sum-pollution" }, fmt1(totals.pollution))
end

local function items_summary(parent, caption, map)
  local keys = P.sorted_keys(map)
  if #keys == 0 then return end
  group_title(parent, caption)
  local t = parent.add({ type = "table", column_count = 5 })
  t.style.horizontal_spacing = 0
  for _, k in ipairs(keys) do flow_button(t, { key = k, rate = map[k] }) end
end

local function status_message(parent, res)
  local caption, style
  if res.status == "missing_rates" then caption, style = { "pp.err-missing-rates" }, "bold_red_label"
  elseif res.status == "unproducible" then caption, style = { "pp.err-unproducible" }, "bold_red_label"
  elseif res.status == "empty" then caption = { "pp.err-empty" }
  else caption, style = { "pp.err-solver", res.status }, "bold_red_label" end
  local l = parent.add({ type = "label", caption = caption, style = style })
  l.style.single_line = false
end

-- Scheda Domanda ----------------------------------------------------------

local function build_demand(panes, s)
  local d = s.demand
  local inputs = panes.inputs
  group_title(inputs, { "pp.demand-help" })
  local g = entry_grid(inputs)
  for i, target in ipairs(d.targets) do
    local c = entry_cell(g)
    chooser(c, target.key, { pp = "elem", list = "demand", index = i })
    number_field(c, target.rate, { pp = "rate", list = "demand", index = i })
    c.add({ type = "label", caption = { "pp.unit-per-minute" } })
    remove_button(c, { pp = "remove", list = "demand", index = i })
  end
  chooser(entry_cell(g), nil, { pp = "elem", list = "demand", index = #d.targets + 1 })
  inputs.add({ type = "button", caption = { "pp.calculate" }, tags = { pp = "calc", mode = "demand" } })

  local res = d.result
  build_rows(panes.rows, res, "demand")
  local sum = panes.summary
  if not res then
    sum.add({ type = "label", caption = { "pp.no-results" } })
  elseif res.status ~= "optimal" then
    status_message(sum, res)
  else
    totals_summary(sum, res.totals)
    items_summary(sum, { "pp.raw" }, res.raw)
    items_summary(sum, { "pp.excess" }, res.excess)
  end
end

-- Scheda Risorse ----------------------------------------------------------

local function build_supply(panes, s)
  local sp = s.supply
  local inputs = panes.inputs

  group_title(inputs, { "pp.products" })
  local pcts = P.effective_pcts(sp.targets)
  local g = entry_grid(inputs)
  for i, target in ipairs(sp.targets) do
    local c = entry_cell(g)
    chooser(c, target.key, { pp = "elem", list = "supply_targets", index = i })
    number_field(c, target.pct, { pp = "rate", list = "supply_targets", index = i })
    c.add({ type = "label", caption = target.pct and "%" or { "pp.auto-pct", fmt(pcts[i]) } })
    remove_button(c, { pp = "remove", list = "supply_targets", index = i })
  end
  chooser(entry_cell(g), nil, { pp = "elem", list = "supply_targets", index = #sp.targets + 1 })

  group_title(inputs, { "pp.resources" })
  local r = entry_grid(inputs)
  for i, e in ipairs(sp.entries) do
    local c = entry_cell(r)
    if e.origin == "user" then
      chooser(c, e.key, { pp = "elem", list = "supply_entries", index = i })
    else
      c.add({ type = "sprite-button", sprite = e.key, style = "yellow_slot_button", tooltip = { "pp.auto-entry" } })
    end
    number_field(c, e.rate, { pp = "rate", list = "supply_entries", index = i })
    if e.rate and e.rate > 0 then
      c.add({ type = "label", caption = { "pp.unit-per-minute" } })
    else
      c.add({ type = "label", caption = "??", style = "bold_red_label" })
    end
    remove_button(c, { pp = "remove", list = "supply_entries", index = i })
  end
  chooser(entry_cell(r), nil, { pp = "elem", list = "supply_entries", index = #sp.entries + 1 })
  local actions = inputs.add({ type = "flow", direction = "horizontal" })
  actions.style.vertical_align = "center"
  actions.style.horizontal_spacing = 16
  actions.add({ type = "button", caption = { "pp.calculate" }, tags = { pp = "calc", mode = "supply" } })
  actions.add({
    type = "checkbox", state = sp.integer or false, caption = { "pp.integer-machines" },
    tooltip = { "pp.integer-machines-tooltip" }, tags = { pp = "integer" },
  })

  local res = sp.result
  build_rows(panes.rows, res, "supply")
  local sum = panes.summary
  if not res then
    sum.add({ type = "label", caption = { "pp.no-results" } })
    return
  end
  if res.status ~= "optimal" then return status_message(sum, res) end

  if res.integer then
    local l = sum.add({ type = "label", caption = { res.approx and "pp.integer-approx" or "pp.integer-note" } })
    l.style.single_line = false
    if res.approx then l.style.font_color = { 1, 0.6, 0.2 } end
  end
  group_title(sum, { "pp.result-products" })
  for _, tr in ipairs(res.targets) do
    local f = sum.add({ type = "flow", direction = "horizontal" })
    f.style.vertical_align = "center"
    flow_button(f, { key = tr.key, rate = tr.pieces })
    f.add({ type = "label", caption = { "pp.per-minute", fmt(tr.pieces) } })
    local l = f.add({ type = "label", caption = { "pp.pct-compare", fmt(tr.pct_requested), fmt(tr.pct_achieved) } })
    l.style.single_line = false
  end
  group_title(sum, { "pp.usage" })
  for _, us in ipairs(res.usage) do
    local f = sum.add({ type = "flow", direction = "horizontal" })
    f.style.vertical_align = "center"
    flow_button(f, { key = us.key, rate = us.used_rounded })
    f.add({ type = "label", caption = { "pp.usage-row", fmt(us.used_rounded), fmt(us.available) } })
    if us.bottleneck then
      f.add({ type = "label", caption = { "pp.bottleneck" }, style = "bold_red_label" })
    else
      f.add({ type = "label", caption = { "pp.leftover", fmt(us.available - us.used_rounded) } })
    end
  end
  group_title(sum, { "pp.totals" })
  totals_summary(sum, res.totals)
end

-- Finestra ----------------------------------------------------------------

local BUILDERS = { demand = build_demand, supply = build_supply }

local function panes_of(content)
  return {
    inputs = find_by_name(content, "pp_inputs"),
    summary = find_by_name(content, "pp_summary"),
    rows = find_by_name(content, "pp_rows"),
  }
end

-- Ricostruisce il contenuto delle sezioni senza toccare i pannelli scorrevoli.
-- which: "demand" | "supply" | nil (entrambe).
-- focus: { mode, tags, scroll } porta in vista l'elemento con quei tag;
--        { mode, results_top = true } riporta in cima sommario e tabella.
function Gui.refresh(player, which, focus)
  local frame = player.gui.screen.pp_main
  if not frame then return end
  local s = state(player.index)
  local tabs = frame.pp_tabs
  for mode, build in pairs(BUILDERS) do
    if not which or which == mode then
      local panes = panes_of(tabs["pp_" .. mode])
      for _, pane in pairs(panes) do pane.clear() end
      build(panes, s)
      if focus and focus.mode == mode then
        if focus.results_top then
          panes.summary.scroll_to_top()
          panes.rows.scroll_to_top()
        elseif focus.tags then
          for _, pane in pairs(panes) do
            local el = find_by_tags(pane, focus.tags)
            if el then pane.scroll_to_element(el, focus.scroll or "in-view"); break end
          end
        end
      end
    end
  end
end

local function build_tab_content(tp, mode)
  local tab = tp.add({ type = "tab", caption = { "pp.tab-" .. mode } })
  local content = tp.add({ type = "flow", name = "pp_" .. mode, direction = "vertical" })
  content.style.vertical_spacing = 8
  local width = SUMMARY_WIDTH + table_width() + 12

  section(content, { "pp.section-inputs" }, "pp_inputs", width, INPUTS_HEIGHT)

  local lower = content.add({ type = "flow", direction = "horizontal" })
  lower.style.horizontal_spacing = 12
  section(lower, { "pp.section-summary" }, "pp_summary", SUMMARY_WIDTH, LOWER_HEIGHT)

  -- Tabella: l'intestazione sta fuori dal pannello che scorre.
  local frame = lower.add({ type = "frame", style = "inside_shallow_frame", direction = "vertical" })
  local sub = frame.add({ type = "frame", style = "subheader_frame" })
  sub.style.horizontally_stretchable = true
  sub.add({ type = "label", caption = { "pp.section-machines" }, style = "subheader_caption_label" })
  local header = frame.add({ type = "flow", direction = "vertical" })
  header.style.padding = { 6, 8, 2, 8 }
  build_header(header)
  frame.add({ type = "line" })
  local rows = frame.add({ type = "scroll-pane", name = "pp_rows", style = "naked_scroll_pane", direction = "vertical" })
  rows.style.padding = 8
  rows.horizontal_scroll_policy = "never"
  rows.vertical_scroll_policy = "always"
  rows.style.width = table_width()
  rows.style.height = LOWER_HEIGHT - 34

  tp.add_tab(tab, content)
end

function Gui.open(player)
  local screen = player.gui.screen
  if screen.pp_main then screen.pp_main.destroy() end
  local frame = screen.add({ type = "frame", name = "pp_main", direction = "vertical" })
  frame.auto_center = true

  local bar = frame.add({ type = "flow", direction = "horizontal" })
  bar.drag_target = frame
  bar.add({ type = "label", caption = { "pp.title" }, style = "frame_title", ignored_by_interaction = true })
  local filler = bar.add({ type = "empty-widget", style = "draggable_space_header", ignored_by_interaction = true })
  filler.style.horizontally_stretchable = true
  filler.style.height = 24
  bar.add({ type = "sprite-button", sprite = "utility/close", style = "frame_action_button", tags = { pp = "close" } })

  local tp = frame.add({ type = "tabbed-pane", name = "pp_tabs", tags = { pp = "tabs" } })
  build_tab_content(tp, "demand")
  build_tab_content(tp, "supply")
  tp.selected_tab_index = state(player.index).tab

  player.opened = frame
  Gui.refresh(player)
  frame.force_auto_center()
end

function Gui.close(player)
  local frame = player.gui.screen.pp_main
  if frame then frame.destroy() end
end

function Gui.toggle(player)
  if player.gui.screen.pp_main then Gui.close(player) else Gui.open(player) end
end

-- Logica ------------------------------------------------------------------

local function list_of(s, name)
  if name == "demand" then return s.demand.targets end
  if name == "supply_targets" then return s.supply.targets end
  if name == "supply_entries" then return s.supply.entries end
end

local function sync(s)
  P.sync_supply(get_model(), target_keys(s.supply.targets), s.supply, s.machine_idx)
end

local function calculate(player, s, mode)
  local model = get_model()
  if mode == "demand" then
    s.demand.result = P.solve_demand(model, s.demand.targets, s.machine_idx)
  else
    sync(s)
    s.supply.result = P.solve_supply(model, s.supply.targets, s.supply, s.machine_idx,
      { integer = s.supply.integer })
    if s.supply.result.status == "missing_rates" then
      player.print({ "pp.err-missing-rates" })
    end
  end
end

local function mode_of(list_name)
  return list_name == "demand" and "demand" or "supply"
end

local function invalidate(s, list_name)
  if list_name == "demand" then s.demand.result = nil else s.supply.result = nil end
end

function Gui.on_elem_changed(event)
  local el = event.element
  local tags = el.tags
  if tags.pp ~= "elem" then return end
  local player = game.get_player(event.player_index)
  local s = state(player.index)
  local list = list_of(s, tags.list)
  local key = key_of_signal(el.elem_value)
  if key then
    if list[tags.index] then
      list[tags.index].key = key
    elseif tags.list == "supply_entries" then
      list[#list + 1] = { key = key, origin = "user" }
    else
      list[#list + 1] = { key = key }
    end
  elseif list[tags.index] then
    table.remove(list, tags.index)
  end
  if tags.list ~= "demand" then sync(s) end
  invalidate(s, tags.list)
  local mode = mode_of(tags.list)
  Gui.refresh(player, mode, { mode = mode, tags = { pp = "elem", list = tags.list, index = tags.index } })
end

function Gui.on_text_changed(event)
  local tags = event.element.tags
  if tags.pp ~= "rate" then return end
  local s = state(event.player_index)
  local entry = list_of(s, tags.list)[tags.index]
  if not entry then return end
  local value = tonumber(event.element.text)
  if value and value <= 0 then value = nil end
  if tags.list == "supply_targets" then entry.pct = value else entry.rate = value end
  if entry.origin == "auto" then s.supply.auto_rates[entry.key] = value end
end

function Gui.on_confirmed(event)
  local tags = event.element.tags
  if tags.pp ~= "rate" then return end
  local mode = mode_of(tags.list)
  Gui.refresh(game.get_player(event.player_index), mode,
    { mode = mode, tags = { pp = "rate", list = tags.list, index = tags.index } })
end

function Gui.on_click(event)
  local tags = event.element.tags
  if not tags.pp then return end
  local player = game.get_player(event.player_index)
  local s = state(player.index)
  if tags.pp == "close" then
    Gui.close(player)
  elseif tags.pp == "remove" then
    local list = list_of(s, tags.list)
    local entry = list[tags.index]
    -- Una voce auto tolta perde la portata: se serve ancora ricompare con ??.
    if entry and entry.origin == "auto" then s.supply.auto_rates[entry.key] = nil end
    table.remove(list, tags.index)
    if tags.list ~= "demand" then sync(s) end
    invalidate(s, tags.list)
    local mode = mode_of(tags.list)
    local index = math.max(1, tags.index - 1)
    Gui.refresh(player, mode, { mode = mode, tags = { pp = "elem", list = tags.list, index = index } })
  elseif tags.pp == "calc" then
    calculate(player, s, tags.mode)
    Gui.refresh(player, tags.mode, { mode = tags.mode, results_top = true })
  elseif tags.pp == "cycle_machine" then
    -- La scelta vale per entrambe le schede: si ricalcolano tutte e due.
    s.machine_idx[tags.group] = (s.machine_idx[tags.group] or 1) + 1
    sync(s)
    if s.demand.result then calculate(player, s, "demand") end
    if s.supply.result then calculate(player, s, "supply") end
    Gui.refresh(player, nil, { mode = tags.mode, tags = { pp = "cycle_machine", mode = tags.mode, row = tags.row } })
  end
end

function Gui.on_checked(event)
  if event.element.tags.pp ~= "integer" then return end
  local player = game.get_player(event.player_index)
  local s = state(player.index)
  s.supply.integer = event.element.state
  if s.supply.result then calculate(player, s, "supply") end
  Gui.refresh(player, "supply", { mode = "supply", results_top = true })
end

function Gui.on_tab_changed(event)
  if event.element.tags.pp ~= "tabs" then return end
  state(event.player_index).tab = event.element.selected_tab_index
end

function Gui.on_closed(event)
  if event.element and event.element.valid and event.element.name == "pp_main" then
    Gui.close(game.get_player(event.player_index))
  end
end

return Gui
