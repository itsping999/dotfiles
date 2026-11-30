#!/usr/bin/env python3
"""Discover macOS cleanup candidates without modifying any files."""

import argparse
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import plistlib
import stat
import subprocess


def normalized(value):
    return "".join(character for character in str(value).casefold() if character.isalnum())


def darwin_directory(key):
    result = subprocess.run(["getconf", key], capture_output=True, text=True)
    path = result.stdout.strip()
    return Path(path).resolve() if result.returncode == 0 and path else None


def measure_directories(siblings):
    parent = next(iter(siblings)).parent
    args = ["-kx", "-d", "1", str(parent)] if len(siblings) >= 32 else ["-skx", *map(str, siblings)]
    try:
        result = subprocess.run(["du", *args], capture_output=True, text=True, errors="replace", timeout=12)
        output, partial = result.stdout, result.returncode != 0
    except subprocess.TimeoutExpired as error:
        output, partial = (error.stdout or b"").decode(errors="replace"), True
    sizes = {}
    for line in output.splitlines():
        size, _, name = line.partition("\t")
        path = Path(name)
        if size.isdigit() and path in siblings:
            sizes[path] = int(size)
    return sizes, parent if partial else None


def app_identifier(path):
    try:
        with (path / "Contents/Info.plist").open("rb") as handle:
            info = plistlib.load(handle)
    except (OSError, ValueError, plistlib.InvalidFileException):
        return None
    identifier = info.get("CFBundleIdentifier") if isinstance(info, dict) else None
    return identifier if isinstance(identifier, str) and identifier else None


def discover(home, query, limit):
    caches = home / "Library/Caches"
    groups = defaultdict(set)
    installed = defaultdict(set)
    unreadable = set()
    sizes = {}
    term = normalized(query) if query else ""
    names = {term} if term else set()

    def matches(path, root):
        relative = normalized(path.relative_to(root))
        return not names or any(name in relative for name in names)

    def add(group, path, owner=None):
        try:
            info = path.lstat()
        except OSError:
            unreadable.add(path)
            return
        if owner is not None and info.st_uid != owner:
            return
        if stat.S_ISREG(info.st_mode):
            sizes[path] = (info.st_blocks + 1) // 2
            groups[group].add(path)
        elif stat.S_ISDIR(info.st_mode):
            groups[group].add(path)

    def children(root):
        try:
            return list(root.iterdir()) if not root.is_symlink() else []
        except (FileNotFoundError, NotADirectoryError):
            return []
        except OSError:
            unreadable.add(root)
            return []

    def packages(root, depth):
        if root.is_symlink() or not root.is_dir():
            return
        for directory, dirs, files in os.walk(root, onerror=lambda error: unreadable.add(error.filename)):
            parent = Path(directory)
            for name in tuple(dirs):
                path = parent / name
                suffix = path.suffix.lower()
                if path.is_symlink() or name.startswith("."):
                    dirs.remove(name)
                elif suffix == ".app":
                    dirs.remove(name)
                    identifier = app_identifier(path)
                    if identifier:
                        installed[identifier.casefold()].add(path)
                        app_name = normalized(path.stem)
                        if term and normalized(identifier) == term and app_name:
                            names.add(app_name)
                elif suffix in {".pkg", ".mpkg"}:
                    dirs.remove(name)
                    if matches(path, root):
                        add("磁盘映像或安装包（核对用途）", path)
                elif root == caches and name in {"Cache", "Code Cache", "GPUCache", "NetworkCache", "ShaderCache"}:
                    dirs.remove(name)
                    if matches(path, root):
                        add("应用内可单独清理的缓存", path)
                elif root == caches and name in {"Cache_Data", "node_modules", "Objects"}:
                    dirs.remove(name)
            for name in files:
                if not name.lower().endswith((".dmg", ".pkg", ".mpkg")):
                    continue
                path = parent / name
                if matches(path, root):
                    add("磁盘映像或安装包（核对用途）", path)
            if len(parent.relative_to(root).parts) + 1 >= depth:
                dirs.clear()

    for root in (Path("/Applications"), home / "Applications", home / "Downloads",
                 home / "Desktop", caches, home / ".cache"):
        packages(root, 6 if root == caches else 4)
    for identifier, paths in installed.items():
        if term and not (term in normalized(identifier) or any(term in normalized(path.name) for path in paths)):
            continue
        if len(paths) > 1:
            groups["同标识的应用副本（核对保留版本）"].update(paths)
        elif term:
            groups["发现的应用本体（只读）"].update(paths)

    for root in (caches, home / ".cache", darwin_directory("DARWIN_USER_CACHE_DIR")):
        if root is None:
            continue
        for path in children(root):
            if matches(path, root):
                add("应用或工具缓存", path)
            elif term:
                for child in children(path):
                    if matches(child, root):
                        add("应用或工具缓存", child)

    for root in (Path("/private/tmp"), darwin_directory("DARWIN_USER_TEMP_DIR")):
        if root is None:
            continue
        for path in children(root):
            if matches(path, root):
                add("临时数据（核对是否在用）", path, owner=os.getuid())

    logs = home / "Library/Logs"
    for root in (logs, logs / "DiagnosticReports", Path("/Library/Logs/DiagnosticReports")):
        for path in children(root):
            if path.name != "DiagnosticReports" and matches(path, root):
                add("日志或崩溃报告（逐项确认）", path)

    if term:
        for root in (home, *(home / "Library" / name for name in (
                "Application Support", "Preferences", "Containers", "HTTPStorages", "Saved Application State"))):
            for path in children(root):
                if (root != home or path.name.startswith(".")) and matches(path, root):
                    add("设置或应用数据（只读）", path)
                elif root.name == "Application Support":
                    for child in children(path):
                        if matches(child, root):
                            add("设置或应用数据（只读）", child)

    directories = defaultdict(set)
    for paths in groups.values():
        for path in paths:
            if path not in sizes:
                directories[path.parent].add(path)
    with ThreadPoolExecutor(max_workers=4) as pool:
        for measured, partial in pool.map(measure_directories, directories.values()):
            sizes.update(measured)
            if partial:
                unreadable.add(partial)
    print("== 动态发现（按分类列出实际占用，目录和子项可能重叠）")
    for group, paths in groups.items():
        rows = []
        for path in paths:
            size = sizes.get(path)
            if size is None:
                unreadable.add(path)
            elif size:
                rows.append((size, path))
        if rows:
            print(f"\n{group}")
            for size, path in sorted(rows, reverse=True)[:limit]:
                shown = Path("~") / path.relative_to(home) if path.is_relative_to(home) else path
                amount = f"{size} KiB" if size < 1024 else f"{size / 1024:.1f} MiB"
                print(f"{amount:>12}  {shown}")
    if unreadable:
        print(f"\n无法读取、已变化或统计超时的路径：{len(unreadable)} 项")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", help="Filter by application name or bundle identifier")
    parser.add_argument("--limit", type=int, default=15, help="Maximum results per category")
    args = parser.parse_args()
    if args.app is not None and not normalized(args.app):
        parser.error("--app requires a name or bundle identifier")
    if args.limit < 1:
        parser.error("--limit must be positive")
    discover(Path.home().resolve(), args.app, args.limit)
