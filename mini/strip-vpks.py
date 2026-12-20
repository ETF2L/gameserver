#!/usr/bin/env python3
# Copyright 2026 ETF2L Contributors, davenonymous
#
# Unpacks a split VPK archive (version 2, as TF2 ships it) into loose files next
# to it, leaving out what a dedicated server does not read, then deletes the
# archive: its directory file and every numbered data file.
#
#   strip-vpks.py --keep-nav cp_badlands --keep-nav cp_sunshine \
#       /home/tf2/server/tf/tf2_misc_dir.vpk /home/tf2/server/hl2/hl2_misc_dir.vpk
#
# Left out: model render data (.vvd, .vtx), shaders (.vcs) and the navigation
# meshes (.nav) of every map not named with --keep-nav. Loose files that already
# exist (Valve ships some next to the archives) are kept as they are. New files
# and directories get the owner of the archive's directory file.

import argparse
import os
import struct
import sys
import zlib
from dataclasses import dataclass
from pathlib import Path

VPK_SIGNATURE = 0x55AA1234
VPK_VERSION = 2
HEADER = struct.Struct("<7I")
ENTRY = struct.Struct("<IHHIIH")
ENTRY_TERMINATOR = 0xFFFF
DATA_IN_DIRECTORY_FILE = 0x7FFF
DROPPED_EXTENSIONS = frozenset({"vvd", "vtx", "vcs"})


@dataclass(frozen=True)
class Entry:
    path: str
    extension: str
    crc: int
    preload: bytes
    archive_index: int
    offset: int
    length: int

    @property
    def size(self):
        return len(self.preload) + self.length


@dataclass(frozen=True)
class Directory:
    dir_file: Path
    data_start: int
    entries: tuple

    @property
    def prefix(self):
        return self.dir_file.name.removesuffix("_dir.vpk")

    def archive_file(self, index):
        return self.dir_file.with_name(f"{self.prefix}_{index:03d}.vpk")


def read_cstring(data, pos):
    end = data.index(b"\0", pos)
    return data[pos:end].decode("utf-8"), end + 1


def parse_directory(dir_file):
    data = dir_file.read_bytes()
    signature, version, tree_size, *_ = HEADER.unpack_from(data, 0)
    if signature != VPK_SIGNATURE or version != VPK_VERSION:
        sys.exit(f"{dir_file}: not a version {VPK_VERSION} VPK directory file")

    entries = []
    pos = HEADER.size
    while True:
        extension, pos = read_cstring(data, pos)
        if not extension:
            break
        while True:
            directory, pos = read_cstring(data, pos)
            if not directory:
                break
            while True:
                name, pos = read_cstring(data, pos)
                if not name:
                    break
                crc, preload_size, archive_index, offset, length, terminator = ENTRY.unpack_from(data, pos)
                pos += ENTRY.size
                if terminator != ENTRY_TERMINATOR:
                    sys.exit(f"{dir_file}: corrupt entry for {directory}/{name}.{extension}")
                preload = data[pos:pos + preload_size]
                pos += preload_size
                entries.append(Entry(
                    path=join_vpk_path(directory, name, extension),
                    extension=extension.strip(),
                    crc=crc,
                    preload=preload,
                    archive_index=archive_index,
                    offset=offset,
                    length=length,
                ))

    if pos != HEADER.size + tree_size:
        sys.exit(f"{dir_file}: tree ends at {pos}, header says {HEADER.size + tree_size}")
    return Directory(dir_file=dir_file, data_start=pos, entries=tuple(entries))


def join_vpk_path(directory, name, extension):
    # A single space stands for "no directory" and "no extension".
    file_name = name if extension == " " else f"{name}.{extension}"
    return file_name if directory == " " else f"{directory}/{file_name}"


def is_needed(entry, kept_navs):
    if entry.extension in DROPPED_EXTENSIONS:
        return False
    if entry.extension == "nav":
        return Path(entry.path).stem in kept_navs
    return True


class ArchiveReader:
    def __init__(self, directory):
        self.directory = directory
        self.handles = {}

    def read(self, entry):
        if entry.length == 0:
            return entry.preload
        handle = self.handle_for(entry.archive_index)
        offset = entry.offset
        if entry.archive_index == DATA_IN_DIRECTORY_FILE:
            offset += self.directory.data_start
        handle.seek(offset)
        data = entry.preload + handle.read(entry.length)
        if len(data) != entry.size:
            sys.exit(f"{entry.path}: archive {entry.archive_index} is truncated")
        return data

    def handle_for(self, index):
        if index not in self.handles:
            source = self.directory.dir_file if index == DATA_IN_DIRECTORY_FILE else self.directory.archive_file(index)
            self.handles[index] = open(source, "rb")
        return self.handles[index]

    def close(self):
        for handle in self.handles.values():
            handle.close()


def make_parents(target, root, owner):
    missing = []
    parent = target.parent
    while parent != root and not parent.exists():
        missing.append(parent)
        parent = parent.parent
    for directory in reversed(missing):
        directory.mkdir()
        os.chown(directory, *owner)


def unpack(directory, kept_navs):
    root = directory.dir_file.parent
    stat = directory.dir_file.stat()
    owner = (stat.st_uid, stat.st_gid)
    counts = {"written": 0, "already loose": 0, "dropped": 0}
    sizes = dict.fromkeys(counts, 0)

    reader = ArchiveReader(directory)
    try:
        for entry in directory.entries:
            target = root / entry.path
            outcome = classify(entry, target, kept_navs)
            counts[outcome] += 1
            sizes[outcome] += entry.size
            if outcome != "written":
                continue
            data = reader.read(entry)
            if zlib.crc32(data) != entry.crc:
                sys.exit(f"{entry.path}: CRC mismatch, archive is damaged")
            make_parents(target, root, owner)
            target.write_bytes(data)
            os.chown(target, *owner)
    finally:
        reader.close()

    for outcome in counts:
        print(f"{directory.dir_file.name}: {outcome}: {counts[outcome]} files, {sizes[outcome] / 1e6:.0f} MB")


def classify(entry, target, kept_navs):
    if not is_needed(entry, kept_navs):
        return "dropped"
    if target.exists():
        return "already loose"
    return "written"


def delete_archive(directory):
    data_files = sorted(directory.dir_file.parent.glob(f"{directory.prefix}_[0-9][0-9][0-9].vpk"))
    for data_file in data_files:
        data_file.unlink()
    directory.dir_file.unlink()
    print(f"{directory.dir_file.name}: deleted with {len(data_files)} data files")


def main():
    parser = argparse.ArgumentParser(description="Unpack VPK archives without the files a dedicated server does not read.")
    parser.add_argument("--keep-nav", action="append", default=[], metavar="MAP",
                        help="keep the navigation mesh of this map (repeatable)")
    parser.add_argument("dir_files", nargs="+", type=Path, metavar="DIR_VPK")
    args = parser.parse_args()

    for dir_file in args.dir_files:
        if not dir_file.name.endswith("_dir.vpk"):
            sys.exit(f"{dir_file}: expected a *_dir.vpk directory file")

    kept_navs = frozenset(args.keep_nav)
    directories = [parse_directory(dir_file) for dir_file in args.dir_files]
    for directory in directories:
        unpack(directory, kept_navs)
        delete_archive(directory)


if __name__ == "__main__":
    main()
