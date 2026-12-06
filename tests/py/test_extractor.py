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


GAME = os.environ.get("QD_GAME_DIR", "")


@unittest.skipUnless(GAME and os.path.isdir(GAME), "set QD_GAME_DIR / --game for integration tests")
class GameIntegrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from qd_pak import Pak

        cls.game = extract.Game(Pak(extract.find_pak(GAME)))
        cls.actors = extract.scan_maps(cls.game, lambda s: None)

    def entries(self):
        out = []
        for a in self.actors:
            c = extract.category(self.game, a)
            if c and a.loc is not None:
                out.append((c, extract.display_name(self.game, a, c)[0]))
        return out

    def test_totals(self):
        counts = {}
        for c, _ in self.entries():
            counts[c] = counts.get(c, 0) + 1
        self.assertEqual(counts["skull"], 69)
        self.assertEqual(counts["egg"], 50)
        self.assertEqual(sum(counts.values()), 696)

    def test_names_come_from_the_game(self):
        names = {n for _, n in self.entries()}
        for n in ("Strange Silver Etched Skull", "Orbewa Egg", "Roasted Poultry", "Wing Stone Fragment"):
            self.assertIn(n, names)


if __name__ == "__main__":
    sys.exit(unittest.main())
