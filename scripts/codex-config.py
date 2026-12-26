#!/usr/bin/env python3
"""Merge dotfiles-managed Codex settings into ~/.codex/config.toml."""

from __future__ import annotations

import argparse
import copy
import datetime as dt
import json
import math
import os
import re
import shutil
import sys
import tempfile
import tomllib
from pathlib import Path
from typing import Any

BARE_KEY = re.compile(r"^[A-Za-z0-9_-]+$")


def parse_toml(path: Path) -> dict[str, Any]:
    try:
        with path.open("rb") as handle:
            data = tomllib.load(handle)
    except tomllib.TOMLDecodeError as exc:
        raise ValueError(f"invalid TOML in {path}: {exc}") from exc
    if not isinstance(data, dict):
        raise ValueError(f"{path} does not contain a TOML table")
    return data


def merge_values(current: dict[str, Any], desired: dict[str, Any], prefix: tuple[str, ...] = ()) -> list[tuple[str, ...]]:
    changes: list[tuple[str, ...]] = []
    for key, value in desired.items():
        path = prefix + (key,)
        if isinstance(value, dict):
            existing = current.get(key)
            if isinstance(existing, dict):
                changes.extend(merge_values(existing, value, path))
            else:
                current[key] = copy.deepcopy(value)
                changes.extend(leaf_paths(value, path))
        else:
            if key not in current or current[key] != value:
                current[key] = copy.deepcopy(value)
                changes.append(path)
    return changes


def leaf_paths(value: Any, prefix: tuple[str, ...] = ()) -> list[tuple[str, ...]]:
    if not isinstance(value, dict):
        return [prefix]
    paths: list[tuple[str, ...]] = []
    for key, item in value.items():
        paths.extend(leaf_paths(item, prefix + (key,)))
    return paths or [prefix]


def differing_paths(current: dict[str, Any], desired: dict[str, Any], prefix: tuple[str, ...] = ()) -> list[tuple[str, ...]]:
    differences: list[tuple[str, ...]] = []
    for key, value in desired.items():
        path = prefix + (key,)
        if isinstance(value, dict):
            existing = current.get(key)
            if not isinstance(existing, dict):
                differences.extend(leaf_paths(value, path))
            else:
                differences.extend(differing_paths(existing, value, path))
        elif key not in current or current[key] != value:
            differences.append(path)
    return differences


def format_path(path: tuple[str, ...]) -> str:
    return ".".join(path)


def format_key(key: str) -> str:
    return key if BARE_KEY.fullmatch(key) else json.dumps(key, ensure_ascii=False)


def format_value(value: Any) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float):
        if math.isnan(value):
            return "nan"
        if math.isinf(value):
            return "inf" if value > 0 else "-inf"
        return repr(value)
    if isinstance(value, str):
        return json.dumps(value, ensure_ascii=False)
    if isinstance(value, list):
        return "[" + ", ".join(format_value(item) for item in value) + "]"
    if isinstance(value, (dt.datetime, dt.date, dt.time)):
        return value.isoformat()
    raise TypeError(f"unsupported TOML value type: {type(value).__name__}")


def emit_table(lines: list[str], path: tuple[str, ...], table: dict[str, Any]) -> None:
    scalar_items = [(key, value) for key, value in table.items() if not isinstance(value, dict)]
    table_items = [(key, value) for key, value in table.items() if isinstance(value, dict)]

    if path:
        if lines and lines[-1] != "":
            lines.append("")
        header = ".".join(format_key(part) for part in path)
        lines.append(f"[{header}]")

    for key, value in scalar_items:
        lines.append(f"{format_key(key)} = {format_value(value)}")

    for key, value in table_items:
        emit_table(lines, path + (key,), value)


def dump_toml(data: dict[str, Any]) -> str:
    lines: list[str] = []
    emit_table(lines, (), data)
    if not lines:
        return ""
    return "\n".join(lines) + "\n"


def backup_target(target: Path) -> Path:
    stamp = dt.datetime.now().strftime("%Y%m%d%H%M%S")
    candidate = target.with_name(f"{target.name}.bak-{stamp}")
    suffix = 1
    while candidate.exists():
        candidate = target.with_name(f"{target.name}.bak-{stamp}.{suffix}")
        suffix += 1
    shutil.copy2(target, candidate)
    os.chmod(candidate, 0o600)
    return candidate


def atomic_write(target: Path, text: str) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=f".{target.name}.", dir=target.parent)
    temporary_path = Path(temporary)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(text)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(temporary_path, 0o600)
        os.replace(temporary_path, target)
    except BaseException:
        temporary_path.unlink(missing_ok=True)
        raise


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--source",
        type=Path,
        default=repo_root / ".codex" / "config.managed.toml",
        help="managed TOML subset (default: .codex/config.managed.toml)",
    )
    parser.add_argument(
        "--target",
        type=Path,
        default=Path.home() / ".codex" / "config.toml",
        help="local Codex config to update",
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true", help="show changes without writing")
    mode.add_argument("--check", action="store_true", help="fail when managed keys are missing or different")
    parser.add_argument("--backup", action="store_true", help="back up target before changing it")
    args = parser.parse_args()

    if not args.source.is_file():
        print(f"error: managed config not found: {args.source}", file=sys.stderr)
        return 2

    try:
        desired = parse_toml(args.source)
        if args.target.exists():
            current = parse_toml(args.target)
        else:
            current = {}
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    if args.check:
        differences = differing_paths(current, desired)
        if differences:
            print("Codex config differs: " + ", ".join(format_path(path) for path in differences))
            return 1
        print("Codex config matches managed settings")
        return 0

    changes = merge_values(current, desired)
    if not changes:
        print("Codex config already up to date")
        return 0

    summary = ", ".join(format_path(path) for path in changes)
    if args.dry_run:
        action = "would create" if not args.target.exists() else "would update"
        print(f"{action} {args.target}: {summary}")
        return 0

    serialized = dump_toml(current)
    if tomllib.loads(serialized) != current:
        print("error: generated TOML failed round-trip validation", file=sys.stderr)
        return 2

    existed = args.target.exists()
    backup_path = backup_target(args.target) if args.backup and args.target.exists() else None
    atomic_write(args.target, serialized)
    action = "updated" if existed else "created"
    print(f"{action} {args.target}: {summary}")
    if backup_path is not None:
        print(f"backup {backup_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
