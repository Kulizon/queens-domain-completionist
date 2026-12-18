"""Extract every save-tracked collectible of Queen's Domain from the game's .pak
and write the data file the in-game Completionist mod reads.

Usage:
  py -3 -I extract.py --game "D:\\Gry\\Queen's Domain" [--out ..\\mod\\Completionist\\Scripts\\qd_data.lua]
  py -3 -I extract.py --game ... --survey      (list every save-tracked actor class, for development)

Only reads the game files. Nothing in the game folder or the saves is changed.
"""
from __future__ import annotations

import argparse
import collections
import datetime
import math
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from qd_asset import MapVal, ObjRef, Package  # noqa: E402
from qd_pak import Pak  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_OUT = os.path.normpath(os.path.join(HERE, "..", "mod", "Completionist", "Scripts", "qd_data.lua"))

MAP_DIR = "/Game/RuinsLevel/Maps/"
SKIP_MAPS = ("ShaderCompile",)

# Friendly area names, by sublevel and by sublevel number prefix.
AREA_BY_MAP = {
    "140_GR_ShopIsleOnly": "Umbada's Islet",
    "760_Dekanima": "Dekanima",
    "760_SZ_AUT": "Record of Sin",
    "740_SZ_Prison": "Forgotten Dungeon",
    "770_SZ_Swamp": "Rotting Cavern",
    "775_JigekiTemple": "Jigeki's Temple",
    "790_SG": "Petrified Garden",
    "800_FinalZone": "Final Zone",
    "900_SipehaWorld": "Sipeha's World",
}
AREA_BY_PREFIX = {
    "0": "Isle of Neasied", "1": "Isle of Neasied", "2": "Obmuer Temple", "3": "Tower of Knowledge",
    "4": "Deimpo Mausoleum", "5": "Ancient World", "6": "Siraatsu Castle", "7": "Underworld",
}

# Collectible categories, in menu order. `icon` is a texture the mod may show.
CHARMS = "/Game/Items/Accessories/RuneVisionAccessory/Charms/"
MENU_ICONS = "/Game/UI/Menus/GameMenuIcons/"
# (id, menu name, icon texture) - icons are the game's own item / inventory-category icons
CATEGORIES = [
    ("skull", "Silver Skulls", "/Game/Items/KeyItems/SecretRelicKey/SkullKeyRelic_Data_Icon"),
    ("egg", "Orbewa Eggs", "/Game/Items/KeyItems/Egg/FishWifeEgg_Icon"),
    ("wall", "Hidden Walls", "/Game/Items/Accessories/RuneVisionAccessory/RuneVisionCharm_Icon"),
    ("chest", "Chests", CHARMS + "Runecharm_Chest_Item_Icon"),
    ("meal", "Meals (Meal Tickets)", "/Game/Items/KeyItems/Mealticket/mealticket_Item_Icon"),
    ("lizard", "Star Lizards", "/Game/Items/Treasure/LizerBag/LizerTreasure_00/LizerTreasure_Data_Icon"),
    ("data", "Data Modules", CHARMS + "Runecharm_Sci_Item_Icon"),
    ("weapon", "Weapons", MENU_ICONS + "WeaponCategoryIcon"),
    ("throwable", "Throwing Weapons", MENU_ICONS + "ThrowablesCategoryIcon"),
    ("accessory", "Accessories", MENU_ICONS + "AccessoryCategoryIcon"),
    ("treasure", "Treasures", MENU_ICONS + "TreasureCategoryIcon"),
    ("energy", "Energy Cells", "/Game/Items/Upgrades/EnergyCell/EnergyCell_Icon"),
    ("fragment", "Crystal Fragments", "/Game/Items/Consumables/WingCrystal/CrystalFragment_Icon"),
    ("upgrade", "Upgrades", MENU_ICONS + "UpgradesCategoryIcon"),
    ("key", "Key Items", MENU_ICONS + "KeyCategoryIcon"),
    ("ink", "Grimoire Ink", "/Game/Items/Consumables/Grimoire/Ink/GrimoireInk_Icon"),
]


def area_name(map_name: str) -> str:
    return AREA_BY_MAP.get(map_name) or AREA_BY_PREFIX.get(map_name[:1], "")


def find_pak(game: str) -> str:
    if game.lower().endswith(".pak") and os.path.isfile(game):
        return game
    for root, _dirs, files in os.walk(game):
        for f in files:
            if f.lower().endswith("-windowsnoeditor.pak"):
                return os.path.join(root, f)
    raise SystemExit(f"no *-WindowsNoEditor.pak found under {game}")


class Game:
    def __init__(self, pak: Pak):
        self.pak = pak
        self._pkg_cache: dict[str, Package | None] = {}
        self._cdo_cache: dict[str, dict] = {}
        self.item_by_pickup: dict[str, dict] = {}  # pickup class path -> item
        self.strings = self._load_strings()
        self.items = self._load_items()

    # -- packages ----------------------------------------------------------

    def package(self, game_path: str) -> Package | None:
        pkg = game_path.split(".", 1)[0]
        if pkg not in self._pkg_cache:
            try:
                self._pkg_cache[pkg] = Package(self.pak.package_bytes(pkg))
            except Exception:  # missing or unparseable package
                self._pkg_cache[pkg] = None
        return self._pkg_cache[pkg]

    def tr(self, s) -> str:
        if not isinstance(s, str):
            return ""
        if s.startswith("@"):
            return self.strings.get(s[1:], s[1:])
        return s

    def _load_strings(self) -> dict[str, str]:
        pkg = self.package("/Game/StringTables/ImportedStringTable")
        if not pkg or not pkg.exports:
            return {}
        e = pkg.exports[0]
        p = pkg.parser_at(e.offset)
        p.props(e.offset + e.size)
        p.c.i32()
        p.c.fstring()  # namespace
        out = {}
        for _ in range(max(p.c.i32(), 0)):
            k = p.c.fstring()
            out[k] = p.c.fstring()
        return out

    def _load_items(self) -> dict[str, dict]:
        """FS_ItemData assets: object path -> {name, icon, tags}."""
        prefix = f"{self.pak.project}/Content/"
        out: dict[str, dict] = {}
        for k in sorted(self.pak.entries):
            if not (k.startswith(prefix) and k.endswith(".uasset") and ("/Items/" in k or "/Artifacts/" in k)):
                continue
            if b"FS_ItemData_C" not in self.pak.read(k):
                continue
            gp = self.pak.game_path(k)
            pkg = self.package(gp)
            if not pkg:
                continue
            for e in pkg.exports:
                if pkg.class_of(e)[0] != "FS_ItemData_C":
                    continue
                p = pkg.props(e)
                icon = p.get("ItemIcon")
                item = {
                    "name": self.tr(p.get("Name")).strip(),
                    "icon": str(icon).split(".", 1)[0] if icon else "",
                    "tags": [t for t in (p.get("ItemTags") or []) if isinstance(t, str)],
                }
                out[f"{gp}.{e.name}"] = item
                pickup = p.get("Pickup BP")
                if pickup and item["name"]:
                    self.item_by_pickup.setdefault(str(pickup), item)
        return out

    def class_defaults(self, class_path: str, depth: int = 0) -> dict:
        """Merged class default properties of a Blueprint class (parent first, child wins)."""
        if class_path in self._cdo_cache:
            return self._cdo_cache[class_path]
        result: dict = {}
        self._cdo_cache[class_path] = result
        if not class_path.startswith("/Game/") or depth > 12:
            return result
        pkg = self.package(class_path)
        if not pkg:
            return result
        cls_name = class_path.rsplit(".", 1)[-1]
        cls = next((e for e in pkg.exports if e.name == cls_name), None)
        if cls and cls.super_index:
            parent = pkg.ref(cls.super_index)
            if parent:
                result.update(self.class_defaults(parent.path, depth + 1))
        cdo = next((e for e in pkg.exports if e.name == f"Default__{cls_name}"), None)
        if cdo:
            for k, v in pkg.props(cdo).items():
                result[k] = v.apply_to(result.get(k)) if isinstance(v, MapVal) else v
        return result


class Actor:
    __slots__ = ("map", "name", "cls", "class_path", "props", "guids", "loc", "yaw", "defaults",
                 "activated_by", "referenced")

    def __init__(self, **kw):
        self.activated_by: list[tuple[str, list[str]]] = []  # (actor name, its GUIDs) that switch this one on
        self.referenced = False  # does any other actor of its sublevel point at it?
        for k, v in kw.items():
            setattr(self, k, v)

    @property
    def class_pkg(self) -> str:
        return self.class_path.split(".", 1)[0]

    def prop(self, name: str):
        """Instance property, falling back to the class default (maps are merged)."""
        if name in self.props:
            v = self.props[name]
            return v.apply_to(self.defaults.get(name)) if isinstance(v, MapVal) else v
        return self.defaults.get(name)


# Properties through which one actor switches others on: a lever's or a rune's
# ActivatableTargets, a gargoyle switch's ThingsToActivate, a receptacle's ActivationTarget.
ACTIVATION_PROP = re.compile(r"(?i)activat|target")


def export_refs(value, out: set[str]) -> set[str]:
    """Names of the same-package objects (exports) a property value points at."""
    if isinstance(value, ObjRef):
        if value.index > 0:
            out.add(value.path)
    elif isinstance(value, dict):
        for v in value.values():
            export_refs(v, out)
    elif isinstance(value, (list, tuple)):
        for v in value:
            export_refs(v, out)
    return out


def scan_maps(game: Game, log) -> list[Actor]:
    pak = game.pak
    maps = sorted(
        gp for k in pak.entries if k.endswith(".umap")
        for gp in [pak.game_path(k)] if gp and gp.startswith(MAP_DIR) and not any(s in gp for s in SKIP_MAPS)
    )
    offsets: dict[str, tuple] = {}
    actors: list[Actor] = []
    # (sublevel, actor name) -> actors that activate it / that point at it in any way
    activators: dict[tuple[str, str], list[tuple[str, list[str]]]] = collections.defaultdict(list)
    referenced: set[tuple[str, str]] = set()
    for m in maps:
        t0 = time.time()
        map_name = m.rsplit("/", 1)[-1]
        pkg = game.package(m)
        game._pkg_cache.pop(m.split(".", 1)[0], None)  # maps are big; don't keep them
        if not pkg:
            log(f"  warning: could not parse {m}")
            continue
        n0 = len(actors)
        for e in pkg.exports:
            cls, cls_path = pkg.class_of(e)
            if "LevelStreaming" in cls:
                p = pkg.props(e)
                world = p.get("WorldAsset")
                tr = (p.get("LevelTransform") or {}).get("Translation") if isinstance(p.get("LevelTransform"), dict) else None
                if world and tr:
                    offsets[str(world).rsplit("/", 1)[-1].split(".", 1)[0]] = tr
                continue
            # Save-tracked actors are Blueprint classes (SavableActor_C children).
            if not cls.endswith("_C") or e.name.startswith("Default__"):
                continue
            p = pkg.props(e)
            guids = [g for g in (p.get("GUIDs") or []) if isinstance(g, str)]
            for key, value in p.items():
                if key in ("RootComponent", "BlueprintCreatedComponents"):
                    continue
                targets = export_refs(value, set()) - {e.name}
                for t in targets:
                    referenced.add((map_name, t))
                    if ACTIVATION_PROP.search(key):
                        activators[(map_name, t)].append((e.name, guids))
            if not guids:
                continue
            loc, yaw = None, 0.0
            root = p.get("RootComponent")
            if isinstance(root, ObjRef) and root.index > 0:
                rp = pkg.props(pkg.export(root.index))
                loc = rp.get("RelativeLocation") or (0.0, 0.0, 0.0)
                rot = rp.get("RelativeRotation")
                if rot:
                    yaw = rot[1]
            actors.append(Actor(map=map_name, name=e.name, cls=cls, class_path=cls_path, props=p, guids=guids,
                                loc=loc, yaw=yaw, defaults=game.class_defaults(cls_path)))
        log(f"  {map_name:<28} {len(actors) - n0:4d} save-tracked actors  ({time.time() - t0:.1f}s)")

    for a in actors:
        off = offsets.get(a.map)
        if a.loc is not None and off:
            a.loc = tuple(a.loc[i] + off[i] for i in range(3))
        a.activated_by = activators.get((a.map, a.name), [])
        a.referenced = (a.map, a.name) in referenced
    return actors


# -- classification -----------------------------------------------------------

def granted_items(a: Actor) -> list[str]:
    """Object paths of the items an actor grants (keys are object refs or soft paths)."""
    grants = a.prop("ItemsToGrant")
    out = []
    if isinstance(grants, list):
        for k, _v in grants:
            if isinstance(k, (ObjRef, str)) and str(k).startswith("/Game/"):
                out.append(str(k))
    return out


def category(game: Game, a: Actor) -> str | None:
    p = a.class_pkg
    c = a.cls
    if c.startswith("SkullKeyRelic"):
        return "skull"
    if "SecretWall" in c:
        return None if a.prop("Don'tCountForAchievement") else "wall"
    if "Chest" in c and "Pickup" not in c and "Runecharm" not in c and "Mimic" not in c:
        return "chest"
    if p.startswith("/Game/Enemies/Mimic/") and "Spawner" in c:
        return "chest"  # a chest that turns out to be a Mimic; the game's chest count includes it
    if "FishWife_Egg" in c:
        return "egg"
    if "GrimoireInk" in p or "GrimoireInk" in c:
        return "ink"
    if p.startswith("/Game/Items/Upgrades/") and "Pedestal" in c:
        return "meal"  # Chef Gagi's meals; a meal ticket lies under each one
    if p.startswith("/Game/Enemies/Lizer_00/Potion_Lizer"):
        return "lizard"
    if "/ScientistUpgrades/WeaponUpgradeUnlock" in p:
        return "data"
    if "/Upgrades/EnergyCell/" in p:
        return "energy"
    if p.startswith(("/Game/Items/Consumables/WingCrystal/CrystalFragment", "/Game/Items/Consumables/TeleporterCrystal/")):
        return "fragment"
    if p.startswith("/Game/Items/Weapons/Daggers/"):
        return "throwable"
    if p.startswith("/Game/Items/Weapons/"):
        return "weapon"
    if p.startswith("/Game/Items/Accessories/"):
        return "accessory"
    if p.startswith("/Game/Items/Treasure/") and "/Coins/" not in p:
        return "treasure"
    if p.startswith("/Game/Items/Upgrades/"):
        return "upgrade"
    if "Recepticle" in c or "Receptacle" in c:
        return None
    if p.startswith(("/Game/Items/KeyItems/", "/Game/Artifacts/")) or p in (
        "/Game/Items/Consumables/Grimoire/Grimoire_Pickup_BP",
        "/Game/Items/Consumables/WingCrystal/WingCrystal_Pickup_BP1",
    ):
        return "key"
    return None


DIFFICULTY = {"EFSPD_Hidden": "hidden", "EFSPD_AccessibleLater": "later"}


def difficulty(a: Actor) -> str:
    d = a.prop("PickupDifficulty")
    return DIFFICULTY.get(str(d).rsplit("::", 1)[-1], "") if d else ""


def pretty_class(c: str) -> str:
    c = re.sub(r"_C$", "", c)
    c = re.sub(r"_(BP|Bp|bp|Pickup|Item|Data)\d*$", "", c)
    c = re.sub(r"_(BP|Bp|bp|Pickup|Item|Data)\d*$", "", c)
    return re.sub(r"(?<=[a-z])(?=[A-Z])", " ", c.replace("_", " ")).strip()


def is_true(v) -> bool:
    return v is True or v == "True"


def unobtainable(a: Actor) -> bool:
    """A pickup that only appears when something activates it, but nothing in its
    sublevel does - a leftover copy that never shows up in the game (the extra
    Plasma Knife and Vampiric Blade in 500_AUT)."""
    return is_true(a.prop("RequireActivation")) and not a.referenced


def switch_opened(a: Actor) -> tuple[list[list[str]], int] | None:
    """For a hidden wall that a lever, rune or another wall opens: the GUIDs of
    those activators and how many of them must be used. Such walls don't save
    their own state (unless SaveActivatedState), the activators do."""
    if not is_true(a.prop("ActivatableMode")) or is_true(a.prop("SaveActivatedState")):
        return None
    groups = [g for _name, g in a.activated_by if g]
    if not groups:
        return None
    need = a.prop("ActivationCountRequirement")
    need = need if isinstance(need, int) and need > 0 else 1
    return groups, min(need, len(groups))


def display_name(game: Game, a: Actor, cat: str) -> tuple[str, str]:
    """(name, icon texture path) for an actor."""
    if cat == "chest" and "Mimic" in a.cls:
        return "Mimic", ""
    for path in granted_items(a):
        it = game.items.get(path)
        if it and it["name"]:
            return it["name"], it["icon"]
    it = game.item_by_pickup.get(a.class_path)
    if it:
        return it["name"], it["icon"]
    if cat == "wall":
        return "Hidden wall", ""
    if cat == "chest":
        return "Chest", ""
    if cat == "lizard":
        return "Star Lizard", ""
    return pretty_class(a.cls), ""


# -- level loading ----------------------------------------------------------------
#
# The game streams its areas through level lists (FS_LevelList: a set of
# sublevels). Triggers you walk through push them on the level manager's stack;
# fast travel to a save point or teleporter (FS_LocationData) loads that
# point's list instead. A teleport of ours does the same as fast travel to the
# save point nearest the item whose list contains the item's sublevel.

LEVEL_LISTS = "/Game/RuinsLevel/Maps/LevelLists/"
AREAS = "/Game/Blueprints/Areas/"


def _assets_under(game: Game, folder: str) -> list[str]:
    out = []
    for k in sorted(game.pak.entries):
        if k.endswith(".uasset"):
            gp = game.pak.game_path(k)
            if gp and gp.startswith(folder):
                out.append(gp)
    return out


def level_lists(game: Game) -> dict[str, list[str]]:
    """Level list object path -> the sublevels it streams in."""
    out: dict[str, list[str]] = {}
    for gp in _assets_under(game, LEVEL_LISTS):
        pkg = game.package(gp)
        for e in (pkg.exports if pkg else []):
            if pkg.class_of(e)[0] == "FS_LevelList":
                out[f"{gp}.{e.name}"] = [n for n in (pkg.props(e).get("LevelNames") or []) if isinstance(n, str)]
    return out


def travel_spots(game: Game, lists: dict[str, list[str]]) -> list[dict]:
    """Save points: where fast travel puts you and the level list it loads there."""
    out = []
    for gp in _assets_under(game, AREAS):
        if "/Other/" in gp:  # developer test zones
            continue
        pkg = game.package(gp)
        for e in (pkg.exports if pkg else []):
            # save points only: the teleporters' data (TeleporterData_C) pairs a hub pad
            # in the Green Ruins with another area's list
            if pkg.class_of(e)[0] != "AreaName_C":
                continue
            p = pkg.props(e)
            ll, td = p.get("LevelList"), p.get("TeleportDestTransform")
            t = td.get("Translation") if isinstance(td, dict) else None
            if ll is None or t is None or str(ll) not in lists:
                continue
            # how fast travel hands the list to the level manager: most save points'
            # lists are trigger lists (like the ones the area's gates push)
            out.append({"name": game.tr(p.get("AreaName")).strip() or e.name, "list": str(ll), "loc": tuple(t),
                        "triggers": is_true(p.get("bLevelListIsFromTriggers"))})
    return out


def pick_spot(spots: list[dict], lists: dict[str, list[str]], map_name: str, loc) -> int | None:
    """Index of the nearest spot whose level list streams `map_name` (None if no list does)."""
    best = None
    for i, s in enumerate(spots):
        if map_name in lists.get(s["list"], ()):
            d = math.dist(loc, s["loc"])
            if best is None or d < best[0]:
                best = (d, i)
    return best[1] if best else None


# -- output ---------------------------------------------------------------------

def lua_str(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


def collectibles(game: Game, actors: list[Actor], spots: list[dict] | None = None,
                 lists: dict[str, list[str]] | None = None) -> list[dict]:
    """The menu's entries, in menu order."""
    entries = []
    for a in actors:
        cat = category(game, a)
        if not cat or a.loc is None or unobtainable(a):
            continue
        name, icon = display_name(game, a, cat)
        e = {
            "cat": cat, "name": name, "icon": icon, "map": a.map, "area": area_name(a.map),
            "x": a.loc[0], "y": a.loc[1], "z": a.loc[2], "yaw": a.yaw, "guids": a.guids,
            "id": f"{a.map}:{a.name}", "diff": difficulty(a), "spot": None, "activators": None, "need": 0,
        }
        if cat == "wall":
            sw = switch_opened(a)
            if sw:
                e["activators"], e["need"] = sw
        if spots and lists:
            e["spot"] = pick_spot(spots, lists, a.map, a.loc)
        entries.append(e)
    order = {c[0]: i for i, c in enumerate(CATEGORIES)}
    entries.sort(key=lambda e: (order[e["cat"]], e["area"], e["name"], e["id"]))
    return entries


def write_lua(path: str, entries: list[dict], version: str, source: str, spots: list[dict] | None = None) -> None:
    lines = [
        "-- Generated by extractor/extract.py - do not edit by hand.",
        f"-- Source: {os.path.basename(source)} (game version {version}), {datetime.date.today().isoformat()}",
        "return {",
        f"  version = {lua_str(version)},",
        "  categories = {",
    ]
    for cid, name, icon in CATEGORIES:
        lines.append(f"    {{ id = {lua_str(cid)}, name = {lua_str(name)}, icon = {lua_str(icon)} }},")
    lines.append("  },")
    lines.append("  -- the game's save points: n = name, l = level list fast travel loads there,")
    lines.append("  -- t = it is a trigger list (bLevelListIsFromTriggers), x/y/z = arrival")
    lines.append("  spots = {")
    for s in spots or []:
        x, y, z = s["loc"]
        t = ", t = true" if s.get("triggers") else ""
        lines.append(f"    {{ n = {lua_str(s['name'])}, l = {lua_str(s['list'])}{t}, x = {x:.0f}, y = {y:.0f}, z = {z:.0f} }},")
    lines.append("  },")
    lines.append("  -- c = category, n = name, m = sublevel, a = area, x/y/z = world position, r = yaw,")
    lines.append("  -- d = game's difficulty tag (hidden / later), i = icon texture, g = save GUIDs,")
    lines.append("  -- s = spot whose level list loads the item's area, ga / gn = GUIDs of the switches that")
    lines.append("  -- open a hidden wall (one list per switch) and how many of them it takes")
    lines.append("  items = {")
    for e in entries:
        g = ", ".join(lua_str(x) for x in e["guids"])
        extra = ""
        if e.get("spot") is not None:
            extra += f", s = {e['spot'] + 1}"
        if e.get("activators"):
            groups = ", ".join("{ " + ", ".join(lua_str(x) for x in grp) + " }" for grp in e["activators"])
            extra += f", ga = {{ {groups} }}, gn = {e['need']}"
        lines.append(
            f"    {{ c = {lua_str(e['cat'])}, n = {lua_str(e['name'])}, m = {lua_str(e['map'])}, a = {lua_str(e['area'])}, "
            f"x = {e['x']:.0f}, y = {e['y']:.0f}, z = {e['z']:.0f}, r = {e['yaw']:.0f}, d = {lua_str(e['diff'])}, "
            f"i = {lua_str(e['icon'])}, id = {lua_str(e['id'])}, g = {{ {g} }}{extra} }},"
        )
    lines.append("  },")
    lines.append("}")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--game", required=True, help="game folder (or the .pak file)")
    ap.add_argument("--out", default=DEFAULT_OUT, help="Lua data file to write")
    ap.add_argument("--survey", action="store_true", help="print every save-tracked actor class and exit")
    args = ap.parse_args()

    log = lambda s: print(s, file=sys.stderr, flush=True)  # noqa: E731
    pak_path = find_pak(args.game)
    version = "?"
    vfile = os.path.join(args.game, "version.txt")
    if os.path.isfile(vfile):
        version = open(vfile, encoding="utf-8", errors="replace").read().strip()
    log(f"reading {pak_path}")
    t0 = time.time()
    game = Game(Pak(pak_path))
    log(f"  {len(game.strings)} strings, {len(game.items)} item definitions")
    actors = scan_maps(game, log)
    log(f"  {len(actors)} save-tracked actors in {time.time() - t0:.0f}s")

    if args.survey:
        counts = collections.Counter()
        for a in actors:
            counts[(category(game, a) or "-", a.class_pkg)] += 1
        for (cat, cls), n in sorted(counts.items()):
            print(f"{cat:<10} {n:4d}  {cls}")
        return

    lists = level_lists(game)
    spots = travel_spots(game, lists)
    log(f"  {len(lists)} level lists, {len(spots)} save points")
    entries = collectibles(game, actors, spots, lists)
    # every icon must be a texture that exists in this game version
    for cid, _name, icon in CATEGORIES:
        if icon and game.pak.content_path(icon) + ".uasset" not in game.pak.entries:
            raise SystemExit(f"category icon missing from the game files: {cid} -> {icon}")
    for e in entries:
        if e["icon"] and game.pak.content_path(e["icon"]) + ".uasset" not in game.pak.entries:
            e["icon"] = ""
    write_lua(args.out, entries, version, pak_path, spots)
    per = collections.Counter(e["cat"] for e in entries)
    log("  " + ", ".join(f"{name}: {per.get(cid, 0)}" for cid, name, _ in CATEGORIES))
    nospot = collections.Counter(e["map"] for e in entries if e["spot"] is None)
    if nospot:
        log("  no save point loads: " + ", ".join(f"{m} ({n})" for m, n in sorted(nospot.items())))
    log(f"wrote {len(entries)} collectibles to {args.out}")


if __name__ == "__main__":
    main()
