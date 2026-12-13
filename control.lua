local Gui = require("scripts.gui")

script.on_init(function()
  storage.players = {}
end)

script.on_configuration_changed(function()
  storage.players = storage.players or {}
  Gui.reset_model()
end)

script.on_event("pp-toggle", function(event)
  Gui.toggle(game.get_player(event.player_index))
end)

script.on_event(defines.events.on_lua_shortcut, function(event)
  if event.prototype_name == "pp-toggle" then
    Gui.toggle(game.get_player(event.player_index))
  end
end)

script.on_event(defines.events.on_gui_click, Gui.on_click)
script.on_event(defines.events.on_gui_elem_changed, Gui.on_elem_changed)
script.on_event(defines.events.on_gui_text_changed, Gui.on_text_changed)
script.on_event(defines.events.on_gui_confirmed, Gui.on_confirmed)
script.on_event(defines.events.on_gui_selected_tab_changed, Gui.on_tab_changed)
script.on_event(defines.events.on_gui_checked_state_changed, Gui.on_checked)
script.on_event(defines.events.on_gui_closed, Gui.on_closed)
