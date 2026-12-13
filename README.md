# Precise Planner

**English** · [Italiano](README.it.md)

A **Factorio 2.1** mod that works out the machines needed for a production line, in two ways:

- **Demand**: say how many items per minute you want and get the machines, ingredients and raw
  materials.
- **Resources**: say how much material you have per minute and how you want to split it between
  products, and get the highest possible output along with the machines it needs.

![Resources mode with whole machines](docs/screenshots/risorse-macchine-intere.png)

## Features

- **One table row per recipe**, from the final products down to the raw materials: machines (whole
  count, exact value and utilization), products and ingredients per minute, electric power,
  pollution. The header stays fixed while scrolling.
- **Shared intermediates added up**: if gears are needed both as a product and for science packs,
  they appear in a single row with the total amount.
- **Fuel as a real ingredient**: stone and steel furnaces burn coal, which is counted like any
  other ingredient.
- **Missing resources flagged**: in Resources mode, if an ingredient is not in the list and cannot
  be built from what is there, the mod adds it with `??` and waits for its rate.
- **Percentages**: an empty field is automatic (with two products and one set to 70%, the other
  gets 30%). The summary shows requested → achieved, the usage of each resource and the
  bottleneck.
- **Whole machines**: an option of Resources mode. Every recipe gets a whole number of machines and
  the product machines run at 100%, so the layout itself keeps the ratio, with no splitters.
  Intermediate machines may slow down without changing it.
- **Machine switching**: clicking a machine icon in the table switches to the next one of the same
  category (Assembler 1 → 2 → 3, stone furnace → electric → steel).

![Resources mode, 70/30](docs/screenshots/risorse-70-30.png)

![Demand mode](docs/screenshots/domanda.png)

## Installation

The mod is not on the mod portal yet. To try it, copy or link the repository folder into the mods
folder, naming it `precise-planner`.

macOS:

```bash
ln -s /path/to/the/repository "$HOME/Library/Application Support/factorio/mods/precise-planner"
```

Windows: `%APPDATA%\Factorio\mods\precise-planner` · Linux: `~/.factorio/mods/precise-planner`

Open it with **Ctrl + Shift + P** (the Control key on Mac too) or from the shortcut bar.

## Usage

**Demand.** Pick a product in the empty slot, type the items per minute and press Calculate. Add
as many products as you like: shared machines are added up.

**Resources.**
1. Pick the products to make. Leave the percentage empty to split evenly, or type it.
2. Resources that are needed and cannot be built from the list show up on their own with `??`
   (yellow slot): type how much you produce per minute. You can also add resources yourself.
3. Press Calculate. Tick **Whole machines** if you want a layout that keeps the ratio by itself.

## How it works

Recipes form a **bipartite graph** of items ↔ recipes, read from the game prototypes (recycling and
barrel recipes are left out). It is not a tree: intermediates are shared, and there can be
by-products and cycles.

The calculation is **linear programming**: one variable per recipe (its number of machines) and
one balance constraint per item. The solver is a two-phase simplex written in Lua, with branch
and bound for the whole machines option.

- **Demand**: meet the requested output while using as few raw materials as possible.
- **Resources**: maximize total output in the requested ratio, with each resource capped at its
  given rate; then round to whole items per minute.
- **Whole machines**: maximize output minus twice the deviation from the percentages, with whole
  machines and product machines at full speed.

**Missing resource rule.** For each ingredient X: if it is in the list, its rate is used; if it
can be built entirely from what is in the list, it is expanded; otherwise X itself is requested
with `??`, not its components. Requested products are always expanded. Fuel does not count when
deciding whether an item can be built: if it is missing, the fuel itself is requested.

## Current limitations

- No modules, beacons, quality or productivity bonuses.
- One recipe per item (the main one); choosing alternative recipes is not available yet.
- Raw materials (ores, oil, water) are leaves: no mining drills or pumps.
- With the whole machines option the search stops after 400 nodes; when that happens the
  summary warns that the solution may not be the best one.

## Development

```
scripts/lp.lua       two-phase simplex and branch and bound
scripts/model.lua    graph from the prototypes: recipes, machines, power, fuel
scripts/planner.lua  missing resource rule, Demand and Resources modes
scripts/gui.lua      tabbed window
tests/run.lua        logic tests outside the game
tests/pp-guitest/    in-game GUI test mod
```

Logic tests (need `luajit` or Lua 5.2):

```bash
luajit tests/run.lua
```

In-game GUI test: `tests/pp-guitest/` is a mod that opens the real window, simulates clicks by
calling the event handlers and saves screenshots to `script-output/ppgui/`. Run it with a
separate mods folder that contains a link to this mod and to `pp-guitest`:

```bash
factorio --mod-directory <folder> --create test.zip
factorio --mod-directory <folder> --load-game test.zip
```

## License

MIT, see [LICENSE](LICENSE).
