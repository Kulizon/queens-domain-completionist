<p align="center"><img src="assets/hero.png" width="100%" alt="QD Completionist: 697 collectibles, track, reveal, teleport - the Completionist menu in Queen's Domain"></p>

# QD Completionist - Queen's Domain 100% completion mod

A **Queen's Domain mod** that helps you reach **100% completion** and find
**all collectibles** - right inside the game, in the game's own style. It adds
a **Completionist** entry to the pause menu with all your **missing items**,
and lets you track, reveal and teleport to them. It is a UE4SS Lua mod for
the PC version of the game.

<p align="center"><img src="assets/screenshots/reveal.png" width="100%" alt="Reveal in Queen's Domain: the icons and distances of a Silver Skull, a hidden wall and a meal nearby, shown through the dungeon walls"></p>

<p align="center"><img src="assets/screenshots/completionist-menu.png" width="100%" alt="The Completionist menu: categories with collected counts (499 / 697, finished ones marked, some hidden from reveal), and the 4 missing Throwing Weapons above the greyed-out collected ones"></p>

## Features

- **Completionist menu** (pause menu, or **F1**): 697 collectibles in 16
  categories - Silver Skulls, Orbewa Eggs, Hidden Walls, Chests, Meals,
  Star Lizards, Data Modules, Weapons, Throwing Weapons, Accessories,
  Treasures, Energy Cells, Crystal Fragments, Upgrades, Key Items,
  Grimoire Ink. Missing ones nearest first, collected ones greyed out. Read
  live from your save.
- **Track** an item (double-click): its icon, distance and height stay on
  screen until you pick it up - even in areas that aren't loaded.
- **Teleport** to an item (right-click), and **Go back** to where you were.
  The game loads the item's surroundings exactly as its own fast travel to
  the nearest save point would, so doors, levers and enemies around it work
  as usual. You take no damage while it loads and for a few seconds after
  you land, so enemies spawning around you can't kill you. At a hidden wall
  you land on the side that opens.
- **Reveal** (**Home**): the icons of the missing items around you, through
  walls. Double-click a category to hide it from reveal.
- **Free-fly** (**F2**): fly through walls to get out of bad spots. While you
  fly, the game loads areas only when you pass its hidden loading points, so
  some places can stay empty. To get somewhere far, teleport from the menu
  instead.

<p align="center"><img src="assets/screenshots/tracking.png" width="100%" alt="A tracked chest: its icon and distance stay on screen in the game world"></p>

<p align="center"><img src="assets/screenshots/pause-menu.png" width="100%" alt="The Completionist entry in the Queen's Domain pause menu"></p>

## Install

You need Queen's Domain for Windows (PC). The mod runs on
[UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) **v4.0.0**.

### 1. Back up first (recommended)

Copy these two folders somewhere safe before installing anything:

- your saves: `%LOCALAPPDATA%\QueensDomain\Saved` (paste that into the
  Explorer address bar)
- the game folder, e.g. `...\steamapps\common\Queen's Domain` (Steam: right-click
  the game > Manage > Browse local files)

### 2a. Install with the script (easiest)

1. Download this repository: green **Code** button > **Download ZIP**, and
   unpack it.
2. Open PowerShell in the unpacked folder and run (with your game folder):

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install.ps1 -GameDir "C:\Path\To\Queen's Domain"
   ```

   It downloads UE4SS v4.0.0 (checksum verified), puts it next to the game's
   exe, turns UE4SS's default mods off and copies the mod in.
3. Start the game and load your save. Press **Esc** - **Completionist** is in
   the pause menu.

### 2b. Install by hand

1. Download `UE4SS_v4.0.0.zip` from the
   [UE4SS releases](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0)
   and unpack it into `Queen's Domain\QueensDomain\Binaries\Win64\` (next to
   `QueensDomain-Win64-Shipping.exe`). You should now have `dwmapi.dll` and a
   `ue4ss` folder there.
2. Open `Win64\ue4ss\Mods\mods.txt` and set every line to `: 0`
   (with UE4SS's default mods on, the game may not find your save).
3. Copy the `mod\Completionist` folder from this repository to
   `Win64\ue4ss\Mods\Completionist`.
4. Start the game, load your save, press **Esc**.

### Uninstall

Delete `Win64\ue4ss\Mods\Completionist` - or run
`.\install.ps1 -GameDir "..." -Uninstall -RemoveUE4SS` to remove UE4SS too.

## Controls

| Where | Input | Action |
|---|---|---|
| Game | **F1** | open the Completionist menu (also in the pause menu) |
| Game | **F2** | free-fly on / off - WASD + mouse, Space up, Alt down, Shift faster |
| Game | **Home** | reveal on / off |
| Menu | double-click an item | track / untrack it |
| Menu | right-click an item | teleport there |
| Menu | double-click a category | show / hide it in reveal |
| Menu | Left / Right, Up / Down | switch list, browse |
| Menu | Esc | close |

The **Help** button in the menu explains all of this in the game.

<p align="center"><img src="assets/screenshots/help.png" width="100%" alt="The in-game Help panel explaining teleport, track, reveal, categories, free-fly and list controls"></p>

## Good to know

- **Back up your save** before installing, and now and then while using
  teleport and free-fly. The mod never writes to your save, but teleporting
  and flying put you in places the game didn't plan for.
- **Stuck after a teleport?** Some items lie in rooms that only open from
  outside. Press **F2** and free-fly through the wall, **F2** again to land.
- **Stuck in an area that didn't load?** Don't fly around looking for it:
  open the menu and teleport to any item nearby. That loads the area properly.
- Progress matches the game's own counters: hidden walls that a lever, rune or
  another wall opens count once their switches are used, and the chest count
  includes the 3 Mimics (as the game's does).
- Collectibles from bosses, shops or quests that aren't lying in the world
  can't be teleported to.
- Made for game version 13540. Other versions may need the collectible data
  regenerated with `extractor/extract.py`.
- Settings (keys, speeds, reveal range) are in
  `Mods\Completionist\Scripts\config.lua`. The default keys avoid those of the
  All-in-One Compass and Seeker's Sight mods.

## For developers

```
extractor/   reads the game's .pak and writes mod/Completionist/Scripts/qd_data.lua
mod/         the UE4SS Lua mod
tests/       Lua tests against a mock of the UE4SS API, plus extractor tests
```

Run the tests with `.\test.ps1` (creates a `.venv` with Lua 5.4 via lupa).

Live test in the game (back up your saves first): `.\install.ps1 -GameDir "..."
-SelfTest -SelfTestLoadSlot 0 -SelfTestWalls -SelfTestAreas -SelfTestQuit`
loads save slot 0 from the title screen, runs every check, visits every hidden
wall and compares its own state with the mod, teleports into every area to
check the game loads it, then closes the game. `-SelfTestShots` instead sets up
the README screenshots. Results:
`Mods\Completionist\selftest_results.txt` and `UE4SS.log`. Install again
without `-SelfTest` afterwards.

## Credits

Inspired by [qd-tools](https://github.com/Skryvvara/qd-tools). Not affiliated
with the developers of Queen's Domain. The repository contains no game files;
`qd_data.lua` lists collectible names and positions read from the game.

MIT licensed.
