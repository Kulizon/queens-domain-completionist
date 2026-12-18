"""Tests for the extractor: the tagged-property parser on hand-made bytes, the
map delta logic, classification, and (with QD_GAME_DIR set) a full run
against the real game files."""
from __future__ import annotations

import os
import struct
import sys
import unittest

import extract
from qd_asset import MapVal, ObjRef, _PropParser, guid_hex


class FakePackage:
    """Just enough of Package for _PropParser: a name table and object refs."""

    def __init__(self, names: list[str], data: bytes = b""):
        self.names = names
        self.b = data

    def _fname(self, index: int, number: int) -> str:
        base = self.names[index]
        return f"{base}_{number - 1}" if number > 0 else base

    def ref(self, index: int):
        return ObjRef(index, f"/Game/Obj{index}.Obj{index}") if index else None


class Writer:
    def __init__(self, names: list[str]):
        self.names = names
        self.b = b""

    def name(self, s: str) -> "Writer":
        if s not in self.names:
            self.names.append(s)
        self.b += struct.pack("<ii", self.names.index(s), 0)
        return self

    def raw(self, b: bytes) -> "Writer":
        self.b += b
        return self

    def tag(self, name: str, typ: str, size: int, extra=lambda w: None) -> "Writer":
        self.name(name).name(typ).raw(struct.pack("<ii", size, 0))
        extra(self)
        return self.raw(b"\0")  # no property guid


def fstring(s: str) -> bytes:
    return struct.pack("<i", len(s) + 1) + s.encode() + b"\0"


def parse(w: Writer) -> dict:
    pkg = FakePackage(w.names, w.b)
    return _PropParser(pkg, 0).props(len(w.b))


class PropertyParserTests(unittest.TestCase):
    def test_simple_values(self):
        w = Writer(["None"])
        w.tag("Count", "IntProperty", 4).raw(struct.pack("<i", -7))
        w.tag("Speed", "FloatProperty", 4).raw(struct.pack("<f", 1.5))
        w.tag("Flag", "BoolProperty", 0, lambda x: x.raw(b"\1"))
        w.tag("Label", "StrProperty", len(fstring("hello!!"))).raw(fstring("hello!!"))
        w.name("None")
        p = parse(w)
        self.assertEqual(p["Count"], -7)
        self.assertEqual(p["Speed"], 1.5)
        self.assertIs(p["Flag"], True)
        self.assertEqual(p["Label"], "hello!!")

    def test_vector_struct_and_guid_array(self):
        w = Writer(["None"])
        w.tag("RelativeLocation", "StructProperty", 12, lambda x: x.name("Vector").raw(b"\0" * 16))
        w.raw(struct.pack("<fff", 1.0, -2.0, 3.5))
        guids = struct.pack("<4I", 0x01, 0xFFFFFFFF, 0x80000000, 0xABCD)
        body = Writer(w.names)
        body.raw(struct.pack("<i", 1)).name("GUIDs").name("StructProperty").raw(struct.pack("<ii", 16, 0))
        body.name("Guid").raw(b"\0" * 16).raw(b"\0").raw(guids)
        w.tag("GUIDs", "ArrayProperty", len(body.b), lambda x: x.name("StructProperty")).raw(body.b)
        w.name("None")
        p = parse(w)
        self.assertEqual(p["RelativeLocation"], (1.0, -2.0, 3.5))
        self.assertEqual(p["GUIDs"], ["00000001FFFFFFFF800000000000ABCD"])

    def test_map_with_removed_keys(self):
        """ItemsToGrant as the game stores it: a delta against the parent class."""
        w = Writer(["None"])
        body = Writer(w.names)
        body.raw(struct.pack("<i", 1)).name("/Game/Old.Old").raw(struct.pack("<i", 0))  # 1 removed key (soft path, empty sub path)
        body.raw(struct.pack("<i", 1)).name("/Game/New.New").raw(struct.pack("<i", 0)).raw(struct.pack("<i", 2))
        w.tag("ItemsToGrant", "MapProperty", len(body.b), lambda x: x.name("SoftObjectProperty").name("IntProperty")).raw(body.b)
        w.name("None")
        m = parse(w)["ItemsToGrant"]
        self.assertIsInstance(m, MapVal)
        self.assertEqual(list(m), [("/Game/New.New", 2)])
        self.assertEqual(m.removed, ["/Game/Old.Old"])
        merged = m.apply_to([("/Game/Old.Old", 1), ("/Game/Keep.Keep", 1)])
        self.assertEqual(sorted(merged), [("/Game/Keep.Keep", 1), ("/Game/New.New", 2)])

    def test_string_table_text(self):
        w = Writer(["None"])
        body = Writer(w.names)
        body.raw(struct.pack("<i", 0)).raw(b"\x0b").name("ImportedStringTable").raw(fstring("key_secretskull_name"))
        w.tag("Name", "TextProperty", len(body.b)).raw(body.b)
        w.name("None")
        self.assertEqual(parse(w)["Name"], "@key_secretskull_name")

    def test_guid_hex(self):
        self.assertEqual(guid_hex(struct.pack("<4I", 1, 2, 3, 0xDEADBEEF)), "000000010000000200000003DEADBEEF")


class FakeActor(extract.Actor):
    def __init__(self, cls: str, path: str, props=None, defaults=None):
        super().__init__(map="100_GR", name="A", cls=cls, class_path=path, props=props or {}, guids=["0" * 32],
                         loc=(0, 0, 0), yaw=0, defaults=defaults or {})


class ClassificationTests(unittest.TestCase):
    def cat(self, cls, pkg, **kw):
        return extract.category(None, FakeActor(cls, f"{pkg}.{cls}", **kw))

    def test_categories(self):
        cases = [
            ("SkullKeyRelic_BP_C", "/Game/Items/KeyItems/SecretRelicKey/SkullKeyRelic_BP", "skull"),
            ("FishWife_Egg_Item_Bp_C", "/Game/Items/KeyItems/Egg/FishWife_Egg_Item_Bp", "egg"),
            ("Chest_C", "/Game/Props/Chest_00/Chest", "chest"),
            ("Meat_Upgrade_Pedestal_C", "/Game/Items/Upgrades/Meat_Upgrade/Meat_Upgrade_Pedestal", "meal"),
            ("Meat_Upgrade_Pickup_C", "/Game/Items/Upgrades/Meat_Upgrade/Meat_Upgrade_Pickup", "upgrade"),
            ("Potion_Lizer_03_C", "/Game/Enemies/Lizer_00/Potion_Lizer_03", "lizard"),
            ("Chakram_Pickup_C", "/Game/Items/Weapons/Daggers/Chakram/Chakram_Pickup", "throwable"),
            ("Scythe_Pickup_C", "/Game/Items/Weapons/Scythe/Scythe_Pickup", "weapon"),
            ("Coin_Item_BP_C", "/Game/Items/Treasure/Coins/Coin_Item_BP", None),
            ("LIB_BookRecepticle_BP_C", "/Game/Items/KeyItems/BookKeys/LIB_BookRecepticle_BP", None),
            ("EnergyCell_Half_Pickup_BP_C", "/Game/Items/Upgrades/EnergyCell/EnergyCell_Half_Pickup_BP", "energy"),
        ]
        for cls, pkg, want in cases:
            with self.subTest(cls=cls):
                self.assertEqual(self.cat(cls, pkg), want)

    def test_mimics_count_as_chests(self):
        """The game's chest total (TotalChestsOpened) includes the chests that turn into a Mimic."""
        self.assertEqual(self.cat("Mimic_Red_Spawner_C", "/Game/Enemies/Mimic/Red/Mimic_Red_Spawner"), "chest")
        self.assertIsNone(self.cat("Mimic_BP_C", "/Game/Enemies/Mimic/Mimic_BP"))
        a = FakeActor("Mimic_Spawner_C", "/Game/Enemies/Mimic/Mimic_Spawner.Mimic_Spawner_C")
        self.assertEqual(extract.display_name(None, a, "chest"), ("Mimic", ""))

    def test_walls_that_dont_count_are_skipped(self):
        self.assertEqual(self.cat("SecretWall_C", "/Game/Blueprints/SecretWall"), "wall")
        self.assertIsNone(self.cat("SecretWall_C", "/Game/Blueprints/SecretWall", props={"Don'tCountForAchievement": True}))
        self.assertIsNone(self.cat("SecretWall_C", "/Game/Blueprints/SecretWall", defaults={"Don'tCountForAchievement": True}))

    def test_difficulty(self):
        a = FakeActor("X_C", "/Game/X.X_C", props={"PickupDifficulty": "EFS_PickupDifficulty::EFSPD_Hidden"})
        self.assertEqual(extract.difficulty(a), "hidden")

    def test_instance_map_merges_with_class_default(self):
        a = FakeActor("X_C", "/Game/X.X_C", props={"ItemsToGrant": MapVal([("/Game/B.B", 1)], ["/Game/A.A"])},
                      defaults={"ItemsToGrant": [("/Game/A.A", 1)]})
        self.assertEqual(extract.granted_items(a), ["/Game/B.B"])


class LinkTests(unittest.TestCase):
    """Which actors switch others on, and what follows from it."""

    def test_export_refs_finds_same_package_objects_anywhere_in_a_value(self):
        v = [ObjRef(12, "SecretWall6"), {"Target": ObjRef(-3, "/Game/Other.Other")}, (ObjRef(7, "Lever"),), None]
        self.assertEqual(extract.export_refs(v, set()), {"SecretWall6", "Lever"})

    def test_pickup_nothing_activates_never_appears(self):
        a = FakeActor("EnergyDagger_Pickup_C", "/Game/Items/Weapons/Daggers/EnergyDagger/EnergyDagger_Pickup.EnergyDagger_Pickup_C",
                      props={"RequireActivation": True})
        self.assertTrue(extract.unobtainable(a))
        a.referenced = True
        self.assertFalse(extract.unobtainable(a), "something in its sublevel switches it on")
        b = FakeActor("Chakram_Pickup_C", "/Game/X.X_C")
        self.assertFalse(extract.unobtainable(b), "no activation needed")

    def test_switch_opened_wall_lists_its_switches(self):
        wall = FakeActor("SecretWall_C", "/Game/Blueprints/SecretWall.SecretWall_C",
                         props={"ActivatableMode": True, "ActivationCountRequirement": 4})
        wall.activated_by = [("Rune1", ["A" * 32]), ("Rune2", ["B" * 32]), ("Hint", []), ("Rune3", ["C" * 32]), ("Rune4", ["D" * 32])]
        groups, need = extract.switch_opened(wall)
        self.assertEqual(groups, [["A" * 32], ["B" * 32], ["C" * 32], ["D" * 32]])
        self.assertEqual(need, 4)

    def test_walls_that_save_themselves_need_no_switches(self):
        plain = FakeActor("SecretWall_C", "/Game/Blueprints/SecretWall.SecretWall_C")
        plain.activated_by = [("Lever", ["A" * 32])]
        self.assertIsNone(extract.switch_opened(plain), "opened by the player, saves its own GUID")
        saving = FakeActor("SecretWall_C", "/Game/Blueprints/SecretWall.SecretWall_C",
                           props={"ActivatableMode": True, "SaveActivatedState": True})
        saving.activated_by = [("Lever", ["A" * 32])]
        self.assertIsNone(extract.switch_opened(saving))
        orphan = FakeActor("SecretWall_C", "/Game/Blueprints/SecretWall.SecretWall_C", props={"ActivatableMode": True})
        self.assertIsNone(extract.switch_opened(orphan), "no known switch: keep its own GUID")

    def test_pick_spot_is_the_nearest_save_point_that_loads_the_sublevel(self):
        lists = {"/L/A.A": ["100_GR", "200_AQ"], "/L/B.B": ["500_AUT"]}
        spots = [{"name": "far A", "list": "/L/A.A", "loc": (9000, 0, 0)},
                 {"name": "near B", "list": "/L/B.B", "loc": (10, 0, 0)},
                 {"name": "near A", "list": "/L/A.A", "loc": (500, 0, 0)}]
        self.assertEqual(extract.pick_spot(spots, lists, "100_GR", (0, 0, 0)), 2)
        self.assertEqual(extract.pick_spot(spots, lists, "500_AUT", (9000, 0, 0)), 1, "only B loads 500_AUT")
        self.assertIsNone(extract.pick_spot(spots, lists, "760_Dekanima", (0, 0, 0)))


GAME = os.environ.get("QD_GAME_DIR", "")


@unittest.skipUnless(GAME and os.path.isdir(GAME), "set QD_GAME_DIR / --game for integration tests")
class GameIntegrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from qd_pak import Pak

        cls.game = extract.Game(Pak(extract.find_pak(GAME)))
        cls.actors = extract.scan_maps(cls.game, lambda s: None)
        cls.lists = extract.level_lists(cls.game)
        cls.spots = extract.travel_spots(cls.game, cls.lists)
        cls.items = extract.collectibles(cls.game, cls.actors, cls.spots, cls.lists)

    def entries(self):
        return [(e["cat"], e["name"]) for e in self.items]

    def test_totals(self):
        counts = {}
        for c, _ in self.entries():
            counts[c] = counts.get(c, 0) + 1
        self.assertEqual(counts["skull"], 69)
        self.assertEqual(counts["egg"], 50)
        self.assertEqual(counts["wall"], 89, "the game's All Secret Doors challenge: TotalSecretDoorsOpened 89")
        self.assertEqual(counts["chest"], 107, "104 chests + 3 Mimics (the game's challenge says 108)")
        self.assertEqual(sum(counts.values()), 697)

    def test_names_come_from_the_game(self):
        names = {n for _, n in self.entries()}
        for n in ("Strange Silver Etched Skull", "Orbewa Egg", "Roasted Poultry", "Wing Stone Fragment"):
            self.assertIn(n, names)

    def test_leftover_knife_copies_are_left_out(self):
        ids = {e["id"] for e in self.items}
        self.assertNotIn("500_AUT:EnergyDagger_Pickup2", ids)
        self.assertNotIn("500_AUT:Vampire_Dagger_Pickup2", ids)
        self.assertIn("600_Castle:EnergyDagger_Pickup_2", ids, "the real Plasma Knife")
        self.assertIn("450_MAUS_darkmaze:Vampire_Dagger_Pickup", ids, "the real Vampiric Blade")

    def test_switch_opened_walls(self):
        walls = {e["id"]: e for e in self.items if e["activators"]}
        self.assertEqual(sorted(walls), ["100_GR:SecretWall6", "300_LIB:SecretWall10", "300_LIB:SecretWall12",
                                         "420_MAUS_mid:SecretWall22"])
        self.assertEqual(walls["100_GR:SecretWall6"]["activators"], [["2E16531443954C5990073BB26D23EDE9"]])
        self.assertEqual((len(walls["300_LIB:SecretWall12"]["activators"]), walls["300_LIB:SecretWall12"]["need"]), (2, 2))

    def test_save_points_say_how_fast_travel_hands_over_their_list(self):
        by_name = {}
        for s in self.spots:
            by_name.setdefault(s["name"], []).append(s["triggers"])
        self.assertEqual(by_name["Knight's Encampment"], [False], "a plain list")
        self.assertEqual(by_name["Crumbling Stairwell"], [True], "a trigger list, like most")
        self.assertGreater(sum(s["triggers"] for s in self.spots), len(self.spots) // 2)

    def test_every_area_but_dekanima_has_a_save_point(self):
        self.assertGreaterEqual(len(self.spots), 30)
        missing = {e["map"] for e in self.items if e["spot"] is None}
        self.assertEqual(missing, {"760_Dekanima"}, "only reached through its event, no level list has it")
        castle = [e for e in self.items if e["map"] == "600_Castle"]
        self.assertTrue(all(self.spots[e["spot"]]["list"].endswith(".AutumnIslandCastle") for e in castle))


if __name__ == "__main__":
    sys.exit(unittest.main())
