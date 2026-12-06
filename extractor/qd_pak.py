"""Reader for the Queen's Domain .pak archive.

Supports what the game ships: UE 4.25+ pak (version 10/11) with an
unencrypted index and uncompressed entries.
"""
from __future__ import annotations

import os
import struct

FOOTER_SIZE = 221
PAK_MAGIC = 0x5A6F12E1
# Serialized FPakEntry header in front of every uncompressed, unencrypted entry.
ENTRY_HEADER = 8 + 8 + 8 + 4 + 20 + 1 + 4


class Reader:
    """Little-endian cursor over a bytes buffer."""

    __slots__ = ("b", "o")

    def __init__(self, b: bytes, o: int = 0):
        self.b = b
        self.o = o

    def u8(self) -> int:
        v = self.b[self.o]
        self.o += 1
        return v

    def i32(self) -> int:
        v = struct.unpack_from("<i", self.b, self.o)[0]
        self.o += 4
        return v

    def u32(self) -> int:
        v = struct.unpack_from("<I", self.b, self.o)[0]
        self.o += 4
        return v

    def i64(self) -> int:
        v = struct.unpack_from("<q", self.b, self.o)[0]
        self.o += 8
        return v

    def u64(self) -> int:
        v = struct.unpack_from("<Q", self.b, self.o)[0]
        self.o += 8
        return v

    def f32(self) -> float:
        v = struct.unpack_from("<f", self.b, self.o)[0]
        self.o += 4
        return v

    def skip(self, n: int) -> None:
        self.o += n

    def take(self, n: int) -> bytes:
        v = self.b[self.o:self.o + n]
        if len(v) != n:
            raise ValueError("read past end of buffer")
        self.o += n
        return v

    def fstring(self) -> str:
        n = self.i32()
        if n == 0:
            return ""
        if n > 0:
            if n > 1 << 20:
                raise ValueError(f"implausible string length {n}")
            return self.take(n)[:-1].decode("latin-1")
        if -n > 1 << 20:
            raise ValueError(f"implausible string length {n}")
        return self.take(-n * 2)[:-2].decode("utf-16-le")


class PakEntry:
    __slots__ = ("offset", "size", "compressed", "encrypted")

    def __init__(self, offset: int, size: int, compressed: bool, encrypted: bool):
        self.offset = offset
        self.size = size
        self.compressed = compressed
        self.encrypted = encrypted


def _decode_entry(enc: bytes, off: int) -> PakEntry:
    c = Reader(enc, off)
    bits = c.u32()
    if bits & 0x3F == 0x3F:
        c.u32()  # explicit compression block size
    encrypted = bool((bits >> 22) & 1)
    method = (bits >> 23) & 0x3F
    offset = c.u32() if (bits >> 31) & 1 else c.u64()
    size = c.u32() if (bits >> 30) & 1 else c.u64()
    return PakEntry(offset, size, method != 0, encrypted)


class Pak:
    def __init__(self, path: str):
        self.path = path
        self.f = open(path, "rb")
        self.entries: dict[str, PakEntry] = {}
        self._read_index()
        self.project = next(
            (k[: -len("/Config/DefaultEngine.ini")] for k in self.entries if k.endswith("/Config/DefaultEngine.ini")),
            "QueensDomain",
        )

    def _read_index(self) -> None:
        f = self.f
        f.seek(0, os.SEEK_END)
        length = f.tell()
        f.seek(length - FOOTER_SIZE)
        c = Reader(f.read(FOOTER_SIZE))
        c.skip(16)  # encryption key guid
        index_encrypted = c.u8()
        magic = c.u32()
        version = c.i32()
        index_off = c.u64()
        index_size = c.u64()
        if magic != PAK_MAGIC:
            raise ValueError("not a UE 4.25+ pak (bad footer magic)")
        if version < 10:
            raise ValueError(f"unsupported pak version {version}")
        if index_encrypted:
            raise ValueError("pak index is encrypted")

        f.seek(index_off)
        c = Reader(f.read(index_size))
        mount = c.fstring()
        c.i32()  # entry count
        c.u64()  # path hash seed
        if c.i32():
            c.skip(8 + 8 + 20)  # path hash index
        if not c.i32():
            raise ValueError("pak has no full directory index")
        dir_off = c.u64()
        dir_size = c.u64()
        c.skip(20)
        encoded = c.take(c.i32())

        f.seek(dir_off)
        d = Reader(f.read(dir_size))
        while mount.startswith("../"):
            mount = mount[3:]
        for _ in range(d.i32()):
            directory = d.fstring().lstrip("/")
            for _ in range(d.i32()):
                name = d.fstring()
                eo = d.i32()
                if eo < 0:
                    continue  # non-encoded entries are not used by this game
                self.entries[mount + directory + name] = _decode_entry(encoded, eo)

    def read(self, path: str) -> bytes:
        e = self.entries.get(path)
        if e is None:
            raise KeyError(f"{path} not in pak")
        if e.compressed or e.encrypted:
            raise ValueError(f"{path} is compressed or encrypted")
        self.f.seek(e.offset + ENTRY_HEADER)
        return self.f.read(e.size)

    # /Game/Foo/Bar -> QueensDomain/Content/Foo/Bar
    def content_path(self, game_path: str) -> str:
        rest = game_path[len("/Game/"):] if game_path.startswith("/Game/") else game_path.lstrip("/")
        return f"{self.project}/Content/{rest}"

    # QueensDomain/Content/Foo/Bar.uasset -> /Game/Foo/Bar
    def game_path(self, pak_path: str) -> str | None:
        prefix = f"{self.project}/Content/"
        if not pak_path.startswith(prefix):
            return None
        rest = pak_path[len(prefix):]
        return "/Game/" + rest.rsplit(".", 1)[0]

    def package_bytes(self, game_path: str) -> bytes:
        """Header (.uasset/.umap) + .uexp of a package, given /Game/... (object suffix allowed)."""
        pkg = game_path.split(".", 1)[0]
        base = self.content_path(pkg)
        if base + ".umap" in self.entries:
            header = self.read(base + ".umap")
        else:
            header = self.read(base + ".uasset")
        exp = self.read(base + ".uexp") if base + ".uexp" in self.entries else b""
        return header + exp
