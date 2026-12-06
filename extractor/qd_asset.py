"""Parser for cooked UE 4.27 packages (.uasset/.umap + .uexp) with classic
tagged property serialization, which is what Queen's Domain uses.

Values come back as plain Python data:
  struct      -> dict (field name -> value), array -> list, map -> list of (k, v)
  object ref  -> ObjRef (index into imports/exports, resolved to a path)
  Vector etc. -> tuple of floats, Guid -> 32-char upper-case hex string
"""
from __future__ import annotations

import struct
from dataclasses import dataclass

from qd_pak import Reader

PACKAGE_TAG = 0x9E2A83C1
PKG_FILTER_EDITOR_ONLY = 0x80000000
EXPORT_ENTRY_SIZE = 104


@dataclass
class Import:
    class_name: str
    name: str
    outer: int


@dataclass
class Export:
    index: int  # 1-based package index
    class_index: int
    super_index: int
    outer: int
    name: str
    size: int
    offset: int


@dataclass(frozen=True)
class ObjRef:
    index: int
    path: str  # /Game/Pkg/Asset.Asset for package-level imports, else the object name

    def __str__(self) -> str:
        return self.path


def guid_hex(raw: bytes) -> str:
    """FGuid (A, B, C, D as little-endian uint32) -> 'AAAAAAAABBBBBBBBCCCCCCCCDDDDDDDD'."""
    a, b, c, d = (int.from_bytes(raw[i:i + 4], "little") for i in (0, 4, 8, 12))
    return f"{a:08X}{b:08X}{c:08X}{d:08X}"


class ParseError(Exception):
    pass


class MapVal(list):
    """A map property: list of (key, value) plus the keys removed relative to
    the archetype (maps are serialized as a delta against the class default)."""

    def __init__(self, entries=(), removed=()):
        super().__init__(entries)
        self.removed = list(removed)

    def apply_to(self, base) -> "MapVal":
        """The full map: `base` (the archetype's map) minus removed keys, plus these entries."""
        if not isinstance(base, list):
            return self
        drop = set(map(str, self.removed)) | {str(k) for k, _ in self}
        merged = [(k, v) for k, v in base if str(k) not in drop] + list(self)
        return MapVal(merged)


class Package:
    def __init__(self, data: bytes):
        self.b = data
        c = Reader(data)
        if c.u32() != PACKAGE_TAG:
            raise ParseError("not an Unreal package")
        legacy = c.i32()
        if legacy != -4:
            c.i32()  # legacy UE3 version
        c.i32()  # UE4 file version
        c.i32()  # licensee version
        custom = c.i32()
        if not 0 <= custom <= 1000:
            raise ParseError("bad custom version count")
        c.skip(custom * 20)
        c.i32()  # total header size
        c.fstring()  # folder name
        flags = c.u32()
        name_count = c.i32()
        name_off = c.i32()
        if not flags & PKG_FILTER_EDITOR_ONLY:
            c.fstring()  # localization id
        c.i32()  # gatherable text count
        c.i32()  # gatherable text offset
        export_count = c.i32()
        export_off = c.i32()
        import_count = c.i32()
        import_off = c.i32()

        c.o = name_off
        self.names: list[str] = []
        for _ in range(name_count):
            self.names.append(c.fstring())
            c.skip(4)  # case-preserving / non-case-preserving hashes

        c.o = import_off
        self.imports: list[Import] = []
        for _ in range(import_count):
            c.skip(8)  # class package
            cls = self._fname(c.i32(), c.i32())
            outer = c.i32()
            name = self._fname(c.i32(), c.i32())
            self.imports.append(Import(cls, name, outer))

        self.exports: list[Export] = []
        for i in range(export_count):
            c.o = export_off + i * EXPORT_ENTRY_SIZE
            class_index = c.i32()
            super_index = c.i32()
            c.i32()  # template
            outer = c.i32()
            name = self._fname(c.i32(), c.i32())
            c.u32()  # object flags
            size = c.i64()
            offset = c.i64()
            self.exports.append(Export(i + 1, class_index, super_index, outer, name, max(size, 0), max(offset, 0)))

    # -- names and references -------------------------------------------

    def _fname(self, index: int, number: int) -> str:
        if not 0 <= index < len(self.names):
            raise ParseError(f"bad name index {index}")
        base = self.names[index]
        return f"{base}_{number - 1}" if number > 0 else base

    def import_path(self, i: int) -> str:
        """Object path of import i (0-based): /Game/Pkg/Asset.Asset when its outer is a package."""
        imp = self.imports[i]
        if imp.outer < 0:
            outer = self.imports[-imp.outer - 1]
            if outer.class_name == "Package":
                return f"{outer.name}.{imp.name}"
            # e.g. Default__Foo_C inside /Game/Pkg/Foo
            return f"{self.import_path(-imp.outer - 1)}:{imp.name}"
        return imp.name

    def ref(self, index: int) -> ObjRef | None:
        if index < 0:
            return ObjRef(index, self.import_path(-index - 1))
        if index > 0 and index <= len(self.exports):
            return ObjRef(index, self.exports[index - 1].name)
        return None

    def class_of(self, e: Export) -> tuple[str, str]:
        """(class name, class object path) of an export."""
        if e.class_index < 0:
            i = -e.class_index - 1
            return self.imports[i].name, self.import_path(i)
        if e.class_index > 0:
            n = self.exports[e.class_index - 1].name
            return n, n
        return "", ""

    def export(self, index: int) -> Export | None:
        return self.exports[index - 1] if 0 < index <= len(self.exports) else None

    # -- properties --------------------------------------------------------

    def props(self, e: Export) -> dict:
        """Tagged properties of an export ({} if they can't be parsed)."""
        if e.offset >= len(self.b):
            return {}
        try:
            return _PropParser(self, e.offset).props(e.offset + e.size)
        except (ParseError, ValueError, IndexError, KeyError, UnicodeDecodeError):
            return {}

    def parser_at(self, offset: int) -> "_PropParser":
        return _PropParser(self, offset)


class _PropParser:
    def __init__(self, pkg: Package, offset: int):
        self.pkg = pkg
        self.c = Reader(pkg.b, offset)

    def name(self) -> str:
        i = self.c.i32()
        n = self.c.i32()
        return self.pkg._fname(i, n)

    def _end(self, size: int) -> int:
        end = self.c.o + size
        if end > len(self.c.b):
            raise ParseError("property overruns package")
        return end

    def _guid_flag(self) -> None:
        if self.c.u8():
            self.c.skip(16)  # property guid

    def props(self, end: int | None = None) -> dict:
        out: dict = {}
        while end is None or self.c.o < end:
            n = self.name()
            if n == "None":
                break
            t = self.name()
            size = self.c.i32()
            idx = self.c.i32()
            if size < 0:
                raise ParseError("negative property size")
            out[n if idx == 0 else f"{n}[{idx}]"] = self.prop(t, size)
        return out

    def prop(self, t: str, size: int):
        c = self.c
        if t == "BoolProperty":
            v = c.u8()
            self._guid_flag()
            return v != 0
        if t == "StructProperty":
            st = self.name()
            c.skip(16)
            self._guid_flag()
            end = self._end(size)
            try:
                v = self.struct(st)
            except (ParseError, ValueError, IndexError):
                v = None
            c.o = end
            return v
        if t in ("ByteProperty", "EnumProperty"):
            enum = self.name()
            self._guid_flag()
            end = self._end(size)
            if t == "ByteProperty" and enum == "None":
                v = c.u8() if size == 1 else None
            else:
                v = self.name()
            c.o = end
            return v
        if t == "MapProperty":
            kt = self.name()
            vt = self.name()
            self._guid_flag()
            end = self._end(size)
            try:
                v = self.map(kt, vt)
            except (ParseError, ValueError, IndexError):
                v = None
            c.o = end
            return v
        if t in ("ArrayProperty", "SetProperty"):
            it = self.name()
            self._guid_flag()
            end = self._end(size)
            try:
                v = self.array(it, t == "SetProperty")
            except (ParseError, ValueError, IndexError):
                v = None
            c.o = end
            return v
        self._guid_flag()
        end = self._end(size)
        try:
            v = self.simple(t)
        except (ParseError, ValueError, IndexError):
            v = None
        c.o = end
        return v

    def _count(self) -> int:
        n = self.c.i32()
        if n < 0 or n > len(self.c.b) - self.c.o:
            raise ParseError(f"implausible element count {n}")
        return n

    def map(self, kt: str, vt: str) -> MapVal:
        key = (lambda: self.props()) if kt == "StructProperty" else (lambda: self.simple(kt))
        val = (lambda: self.props()) if vt == "StructProperty" else (lambda: self.simple(vt))
        removed = [key() for _ in range(self._count())]
        out = []
        for _ in range(self._count()):
            k = key()
            out.append((k, val()))
        return MapVal(out, removed)

    def array(self, it: str, is_set: bool) -> list:
        if is_set and self.c.i32() != 0:
            raise ParseError("sets with removed keys are not supported")
        n = self._count()
        if it == "StructProperty":
            if is_set:
                raise ParseError("struct sets are not supported")
            self.name()  # inner name
            self.name()  # inner type
            self.c.skip(8)  # size + array index
            st = self.name()
            self.c.skip(16)
            self._guid_flag()
            return [self.struct(st) for _ in range(n)]
        return [self.simple(it) for _ in range(n)]

    def text(self):
        c = self.c
        c.i32()  # flags
        history = c.u8()
        if history == 255:  # none
            return c.fstring() if c.i32() else ""
        if history == 0:  # base: namespace, key, source string
            c.fstring()
            c.fstring()
            return c.fstring()
        if history == 11:  # string table entry
            self.name()  # table id
            return "@" + c.fstring()
        raise ParseError(f"unsupported text history {history}")

    def simple(self, t: str):
        c = self.c
        if t == "IntProperty":
            return c.i32()
        if t == "FloatProperty":
            return c.f32()
        if t in ("NameProperty", "EnumProperty"):
            return self.name()
        if t in ("ObjectProperty", "ClassProperty", "InterfaceProperty", "WeakObjectProperty", "LazyObjectProperty"):
            return self.pkg.ref(c.i32())
        if t == "StrProperty":
            return c.fstring()
        if t == "TextProperty":
            return self.text()
        if t in ("BoolProperty", "ByteProperty", "Int8Property"):
            return c.u8()
        if t in ("Int16Property", "UInt16Property"):
            v = int.from_bytes(c.take(2), "little", signed=t == "Int16Property")
            return v
        if t == "UInt32Property":
            return c.u32()
        if t in ("Int64Property", "UInt64Property"):
            return c.i64()
        if t == "DoubleProperty":
            return struct.unpack("<d", c.take(8))[0]
        if t in ("SoftObjectProperty", "SoftClassProperty"):
            path = self.name()
            c.fstring()  # sub path
            return path
        raise ParseError(f"unsupported element type {t}")

    def floats(self, n: int) -> tuple:
        return tuple(self.c.f32() for _ in range(n))

    def struct(self, st: str):
        c = self.c
        if st in ("Vector", "Rotator"):
            return self.floats(3)
        if st in ("Quat", "LinearColor", "Vector4", "Plane"):
            return self.floats(4)
        if st == "Vector2D":
            return self.floats(2)
        if st == "Guid":
            return guid_hex(c.take(16))
        if st == "IntPoint":
            return (c.i32(), c.i32())
        if st == "Color":
            return c.u32()
        if st in ("DateTime", "Timespan", "FrameNumber"):
            return c.i64()
        if st == "Box":
            c.skip(25)
            return None
        if st == "Box2D":
            c.skip(17)
            return None
        if st == "GameplayTagContainer":
            return [self.name() for _ in range(self._count())]
        if st == "GameplayTag":
            return self.name()
        if st in ("SoftObjectPath", "SoftClassPath"):
            path = self.name()
            c.fstring()
            return path
        return self.props()


def get_prefix(d: dict, prefix: str):
    """First field whose name starts with prefix (Blueprint struct members carry GUID suffixes)."""
    if not isinstance(d, dict):
        return None
    for k, v in d.items():
        if k.startswith(prefix):
            return v
    return None
