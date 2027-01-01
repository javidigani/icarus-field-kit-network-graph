# Icarus Network Graph

A power and water network mod for the Steam game **Icarus** that shows nearby generators, pumps, storage and the devices that use them as a graph, built as a [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) Lua mod.

**For players who love Icarus but can't play it every day.** These mods don't play the game for you. They get you back into it faster. This one helps you **pick up where you left off**: it shows how your base is wired and what runs short, and fixing it stays up to you.

- Shows what makes a resource, what stores it and what uses it.
- Compares output with demand for each network, and shows what is spare or how much is missing.
- Marks which networks depend on each other. For example, a water pump gets a red note when the power network it runs on is short.
- Shows which devices are on, idle or off.
- Has a second view, a wiring diagram, that shows which device is connected to which wire or pipe, in what order, and where a wire ends loose.
- Opens from the F2 menu, and hides itself while a menu is open.

It only reads game state. It does not change any game file or save data, and it never switches devices or changes priorities.

![Mock-up with made-up numbers](preview.png)

![Mock-up of the wiring diagram with a made-up base](wiring.png)

*Both pictures are rendered from the mod's layout code with made-up data. They are not game screenshots.*

Part of the **Icarus Field Kit**: the [Icarus Field Kit app](https://github.com/javidigani/icarus-field-kit) installs these mods, keeps them up to date and turns each one on or off.

## Install with the Icarus Field Kit app (easiest)

The Icarus Field Kit app is the easiest way to install the Field Kit mods and turn them on or off. It is a small program for Windows, and it can install UE4SS for you too.

1. Download [IcarusFieldKit-Setup.exe](https://github.com/javidigani/icarus-field-kit/releases/latest/download/IcarusFieldKit-Setup.exe) and run it. Windows may warn about an unknown publisher, because the app isn't signed. To run it anyway, choose **More info**, then **Run anyway**.
2. Open **Icarus Field Kit** from the Start menu.
3. Confirm the Icarus folder it finds, or choose the folder yourself.
4. Close Icarus. If the app offers to install UE4SS, do that first. Then turn on **Network Graph** with its switch. The first time, that also installs it.

If you'd rather not install the app, its [releases page](https://github.com/javidigani/icarus-field-kit/releases/latest) also has a zip with the same program. Extract it into a folder of its own and open `Icarus Field Kit.exe`.

If you only want this one mod, you can install it without the app, with an AI agent or by hand:

## Install with an AI agent

If you use an AI coding agent that can work with files on your PC (for example Claude Code), paste this prompt into it:

```text
Install the Icarus network graph mod from https://github.com/javidigani/icarus-field-kit-network-graph
on this Windows PC, following the "Manual install" steps in its README.

1. Find my Icarus install through Steam (check every Steam library folder listed in
   steamapps\libraryfolders.vdf). The target folder is
   <library>\steamapps\common\Icarus\Icarus\Binaries\Win64.
2. If UE4SS is not already there (no dwmapi.dll and ue4ss folder in Win64), download the
   stable UE4SS v4.0.0 zip (UE4SS_v4.0.0.zip, not the zDEV one) from
   https://github.com/UE4SS-RE/RE-UE4SS/releases and extract dwmapi.dll and the ue4ss
   folder into Win64.
3. Copy the IcarusFieldKit_NetworkGraph folder from the repository into Win64\ue4ss\Mods\, keeping
   its enabled.txt file. If an older version is there, replace only that folder
   and keep IcarusFieldKit_NetworkGraph_settings.txt in Mods, which holds my settings.
   If there is a folder called IcarusVanillaPlus_NetworkGraph
   or IcarusNetworkGraph, the mod's earlier names, rename it to
   IcarusFieldKit_NetworkGraph before copying, and remove its line from Mods\mods.txt if it has one.
4. Apart from that folder, only add new files. Don't change, move or delete any existing
   game file, and don't touch my save data.
5. Before each step, tell me what you will download or copy and where, and wait for my OK.
   At the end, list every file you added so I can remove them later.
```

Then start Icarus and load into a prospect. Check the agent's steps before you approve them, as you would with any download.

## Manual install

You only copy UE4SS and this mod folder into the game's `Win64` folder by hand.

1. Download the **stable UE4SS v4.0.0** release (the `UE4SS_v4.0.0` zip, not the `zDEV` one) from
   https://github.com/UE4SS-RE/RE-UE4SS/releases
2. Extract `dwmapi.dll` and the `ue4ss` folder into
   `<Steam library>\steamapps\common\Icarus\Icarus\Binaries\Win64`.
   These are new files; no existing game file is changed. Skip steps 1 and 2 if another mod already added UE4SS.
3. Copy the `IcarusFieldKit_NetworkGraph` folder from this repository into
   `...\Win64\ue4ss\Mods\`, so you end up with `...\Win64\ue4ss\Mods\IcarusFieldKit_NetworkGraph\Scripts\main.lua`.
   The `enabled.txt` file inside it turns the mod on.
4. Start Icarus and load into a prospect. Stand near a powered base and press F2. If the menu has a **Network graph** slice, point at it first. Click **Power & water**, and the graph appears top-right. **Wiring** beside it shows the wiring diagram.

A dedicated server needs nothing installed.

### Updating

The app updates the mod for you. If you installed it without the app:

Close Icarus and replace the mod's folder with the new one. Your settings are kept beside it, in `ue4ss\Mods\IcarusFieldKit_NetworkGraph_settings.txt`. If you changed settings in `Scripts\main.lua` of an earlier version, set them again in that file.

The folder was called `IcarusVanillaPlus_NetworkGraph` before, and `IcarusNetworkGraph` before that. If you have one of those, close Icarus, rename it to `IcarusFieldKit_NetworkGraph`, and copy the new folder over it. If `ue4ss\Mods\mods.txt` has a line for the earlier name, delete that line. The mod renames its files in `ue4ss\Mods` that start with the earlier name. If both folders are there and turned on, only the old one runs.

## Controls

| Key | Action |
| --- | --- |
| F2 | Open or close the menu: **Power & water** shows or hides the graph, **Wiring** the wiring diagram |

Each Field Kit mod with something to show has one slice in the menu. Point at **Network graph**, and its two views slide out as smaller slices. A click on the big slice shows the graph, or hides the view that is on the screen. The middle of the menu says what a click does. F2 or Esc closes it without a choice. If this is your only mod with something to show, the two views are the big slices. They share one place on the screen, so showing one hides the other.

The key is the same for all Field Kit mods. To use another one, change `KEY` in `ue4ss\Mods\IcarusFieldKit_menu.txt` and restart the game. The file appears after the first start. Pick a key the game doesn't use: F3, for example, is its Take Screenshot key.

These settings are in `ue4ss\Mods\IcarusFieldKit_NetworkGraph_settings.txt`, which appears after the first start. Restart the game after a change. Delete the file to go back to the defaults.

| Setting | What it does |
| --- | --- |
| `RADIUS_M` | How close one of a network's devices must be for the network to appear (100 m) |
| `MAX_NETWORKS` | How many of the nearest networks to follow (6) |

To try a base's power and water without starting the game, download [docs/simulation.html](docs/simulation.html) and open it in a browser.

## Reading the graph

- **Left to right:** what makes and stores the resource, the network itself, and what uses it. Networks in Icarus are shared pools, so devices link to the network and not to each other. Thicker lines carry more.
- **Making** is current and maximum output, and **Needed** is demand. The bar compares demand with maximum output.
- **Edge colours:** green devices are on, amber ones are idle and grey ones are off.
- **"needs Power 1"** and **"feeds Water 1"** mark a device that uses one network to supply another.
- **Totals cover the whole network**, including devices further away than 100 m.
- **Large bases:** up to 12 kinds of device fit on each side, and fewer when several networks share the panel. The rest are added up in one row.

## Reading the wiring diagram

It shows what is connected to what, not where things stand.

- **Each step is one level deeper.** Follow the wires down and to the right from the sources. Whatever is further along the same wire is indented one more level, whether the wire goes from device to device or has joins along the way.
- **Things on the same join share a level.** Sources on the first join are on its left.
- **Diamonds** are joins between wires. When other wires go on from a device, they start below its box.
- **"x12 in a row"** on a very large network is a chain of the same device, folded into one row.
- **Red cross:** a wire that ends without a device or a join.
- **"Water 1" in a box** means that the device is also on that network. The distance is how far it is from you.

How the mod knows a connection depends on who runs the world. It uses the best source it has for each wire end:

| Source | Available | Shown as |
| --- | --- | --- |
| The world's own records | In single player and when you host | Solid |
| The wire that a device reports | Everywhere, one wire per device | Solid |
| What touches what on the same network | Everywhere | Dashed, with hollow diamonds |

On a dedicated server or in someone else's world, the game doesn't send the full list of connections to your PC, so some links are worked out. When a wire ends between two devices, the diagram names both instead of picking one.

## Uninstall

Delete the `IcarusFieldKit_NetworkGraph` folder, and `IcarusFieldKit_NetworkGraph_settings.txt` beside it. If you remove all Field Kit mods, delete `IcarusFieldKit_menu.txt` and, if it is there, `IcarusVanillaPlus_menu.txt` too. To remove UE4SS entirely, delete `dwmapi.dll` and the `ue4ss` folder from `Win64`; this also stops any other UE4SS mods.

## Troubleshooting

Look in `...\Win64\ue4ss\UE4SS.log` for lines starting with `[IcarusFieldKit_NetworkGraph]`.

- `loaded, F2 opens the menu with the power and water graph and the wiring`: the mod started.
- `Power 1: supply 10250/10250, demand 4950 ...`: the server's answer for a network, logged once so you can compare it with the game's own network inspector.
- `wiring: 12 runs, 9 devices; links: ...`: how many connections came from each source.
- `wires: ...`: part of the wiring couldn't be read. The diagram works out what it can.
- `error: ...`: something went wrong. The same error is not repeated.

If a network stays on "Asking the server", the server hasn't sent a usable answer for it yet. The mod keeps asking while the panel is open.

## Files

| Path | What it does |
| --- | --- |
| `Scripts/main.lua` | Entry point: default settings, menu entries, timer |
| `Scripts/renamed.lua` | Keeps the mod from running twice while a copy under an earlier name is still turned on |
| `Scripts/bar.lua` | Tells the optional Icarus Field Kit icon bar that this mod is running |
| `Scripts/menu.lua`, `Scripts/wheel.lua` | The menu, the same in every Field Kit mod that has something to show |
| `Scripts/fonts.lua` | Finds the game's own fonts |
| `menu/` | The pictures of the menu |
| `IcarusFieldKit_menu.txt` | In `ue4ss\Mods`: the key that opens the menu |
| `Scripts/options.lua` | Reads your settings, and writes the file at the first start |
| `Scripts/game.lua` | Reads nearby devices and asks the server about their networks |
| `Scripts/tracker.lua` | Keeps track of devices by name |
| `Scripts/poller.lua` | Takes turns asking about each network and checks the answers |
| `Scripts/model.lua` | Works out shortages and which networks depend on each other |
| `Scripts/layout.lua` | Arranges the graph |
| `Scripts/wires.lua` | Works out what each wire and pipe is connected to |
| `Scripts/schematic.lua` | Arranges the wiring diagram |
| `Scripts/panel.lua` | Draws both views in the game |
| `tests/logic_test.lua` | Checks the logic outside the game: `lua IcarusFieldKit_NetworkGraph/tests/logic_test.lua` (Lua 5.4) |
| `tests/menu_test.lua` | Checks the menu against a small stand-in for the game: `pip install lupa`, then `python tests/run_menu.py` |
| `docs/` | Interactive simulation of the graph and the wiring diagram, see [docs/README.md](docs/README.md) |
| `.github/` | Publishes a release with the mod's zip, started by hand from the Actions tab |

Tested with Icarus 3.1.1 and UE4SS v4.0.0, on one power network on a dedicated server: the totals, demand and device counts matched the game's own inspector. Water networks, storage and the wiring diagram have not been checked in the game yet. The menu and its options were tested in single player.

## How does this mod control performance impact and lag?

Icarus can lag on its own, so this mod is built to stay out of the way:

- **Client-side only.** It runs on your PC, and a dedicated server needs nothing installed.
- **Small server requests, only while the graph is open.** It asks about one network at a time, with the same request as the game's own network inspector. It stops when you close the graph. While a menu is open it sends no new requests, so it doesn't interfere with that inspector.
- **Almost idle while closed.** It only notes the names of newly created devices, and a timer checks 4 times a second whether the graph is open.
- **One full device scan per map load.** Scanning every object in the game is what usually causes hitches in UE4SS mods. This mod scans for devices the first time you open the graph after loading a map, and once more per game session to find the game's fonts. After that it looks devices up by name.
- **Wires are read only while the wiring diagram is open,** in small parts, and their shapes are kept for 15 seconds.
- **No per-frame work.** While open, it re-reads nearby devices once a second and updates the panel 4 times a second. Only the parts that changed are redrawn.
- **The menu costs almost nothing while it is closed.** Each frame it only looks whether you pressed the key or chose something. Its pictures are loaded when you first open it in a world.
- **Read-only.** It never changes game state or save data.

## License

Apache License 2.0, see [LICENSE](LICENSE).
