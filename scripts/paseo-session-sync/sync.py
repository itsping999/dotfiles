#!/usr/bin/env python3
"""把 Paseo 中 Agent 的归档/删除/取消归档状态同步到对应的 Agent 会话。

支持的 provider：
- claude：Claude Code 没有原生的归档/删除命令。归档时把会话文件从
  ~/.claude/projects（以及 file-history、session-env 等会话级目录）移动到
  ~/.claude/archived_sessions 下相同相对路径；取消归档时移回；删除时删除
  活跃与归档两处文件。
- codex：调用 codex CLI 的 archive / unarchive / delete 命令，读写
  ~/.codex/state_5.sqlite 和维护 ~/.codex/sessions、archived_sessions。
- antigravity：Antigravity CLI 没有归档命令。归档时把
  ~/.gemini/antigravity-cli 下的 conversations/<id>.db* 和 brain/<id> 移动到
  archived_sessions 下相同相对路径；取消归档时移回；删除时删除这些文件并
  清理 conversation_summaries.db 中的摘要行。

Paseo 删除 Agent 后本地记录文件会消失，因此用本脚本上次同步时的快照
（state.json）识别被删除的 Agent，再删除对应的 provider 会话。首次运行只
建立基线并修正当前已归档 Agent 的会话状态，不会删除任何 provider 会话。
"""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import time
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

# 允许测试时把整套路径指向临时目录；正常运行不设置该变量。
HOME = Path(os.environ.get("PASEO_SESSION_SYNC_HOME") or Path.home()).expanduser()
PASEO_AGENTS_DIR = HOME / ".paseo" / "agents"
CLAUDE_DIR = HOME / ".claude"
CLAUDE_PROJECTS_DIR = CLAUDE_DIR / "projects"
CLAUDE_ARCHIVE_DIR = CLAUDE_DIR / "archived_sessions"
CODEX_HOME = Path(os.environ.get("CODEX_HOME") or (HOME / ".codex")).expanduser()
CODEX_DB = CODEX_HOME / "state_5.sqlite"
ANTIGRAVITY_CLI_DIR = HOME / ".gemini" / "antigravity-cli"
ANTIGRAVITY_ARCHIVE_DIR = ANTIGRAVITY_CLI_DIR / "archived_sessions"
ANTIGRAVITY_SUMMARIES_DB = ANTIGRAVITY_CLI_DIR / "conversation_summaries.db"
STATE_DIR = HOME / ".local" / "state" / "paseo-session-sync"
STATE_FILE = STATE_DIR / "state.json"
LOCK_FILE = STATE_DIR / "sync.lock"
LOG_FILE = STATE_DIR / "sync.log"

SESSION_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
CLAUDE_AUX_DIRS = ("file-history", "session-env")
CLAUDE_AUX_FILES = (("todos", ".json"), ("plans", ".md"))
SUPPORTED_PROVIDERS = ("claude", "codex", "antigravity")
PROVIDER_LABELS = {
    "claude": "Claude Code",
    "codex": "Codex",
    "antigravity": "Antigravity",
}


def now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"


def record_action(actions, agent_id, provider, session_id, action, detail):
    actions.append(
        {
            "agentId": agent_id,
            "provider": provider,
            "sessionId": session_id,
            "action": action,
            "detail": detail,
        }
    )


# ---------------------------------------------------------------------------
# 读取 Paseo Agent 记录


def load_paseo_agents():
    """读取所有已持久化的 Paseo Agent 记录（含已归档）。"""
    agents = {}
    warnings = []
    if not PASEO_AGENTS_DIR.is_dir():
        return agents, warnings
    for path in sorted(PASEO_AGENTS_DIR.glob("*/*.json")):
        try:
            record = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            warnings.append(f"无法读取 Paseo Agent 记录 {path}: {exc}")
            continue
        if not isinstance(record, dict) or not record.get("id") or not record.get("provider"):
            continue
        agents[str(record["id"])] = record
    return agents, warnings


def extract_agent_sessions(record):
    """返回 Agent 当前及历史使用过的 provider 会话列表（去重）。"""
    default_provider = normalize_provider(record.get("provider"))
    handles = [record.get("persistence")] + list(record.get("previousSessions") or [])
    sessions = []
    seen = set()
    for handle in handles:
        if not isinstance(handle, dict):
            continue
        provider = normalize_provider(handle.get("provider") or default_provider)
        if provider == "antigravity":
            session_id = extract_antigravity_conversation_id(handle)
        elif provider == "codex":
            session_id = handle.get("nativeHandle") or handle.get("sessionId")
        else:
            session_id = handle.get("sessionId") or handle.get("nativeHandle")
        if not provider or not session_id:
            continue
        session_id = str(session_id)
        if not SESSION_ID_RE.fullmatch(session_id):
            continue
        key = (provider, session_id)
        if key in seen:
            continue
        seen.add(key)
        sessions.append({"provider": provider, "sessionId": session_id})
    return sessions


def extract_antigravity_conversation_id(handle):
    """从 Paseo 插件持久化字段中取出 Antigravity 的 conversationId。"""
    candidates = []
    metadata = handle.get("metadata")
    if isinstance(metadata, dict):
        candidates.append(metadata.get("pluginProviderPersistence"))
    for key in ("sessionId", "nativeHandle"):
        raw = handle.get(key)
        if isinstance(raw, str) and raw.startswith("plugin:"):
            try:
                candidates.append(json.loads(raw[len("plugin:"):]))
            except json.JSONDecodeError:
                pass
        elif raw is not None:
            candidates.append(raw)
    for candidate in candidates:
        for value in _antigravity_ids_from_persistence(candidate):
            if SESSION_ID_RE.fullmatch(value):
                return value
    return None


def _antigravity_ids_from_persistence(candidate):
    if isinstance(candidate, str):
        yield candidate
        return
    if not isinstance(candidate, dict):
        return
    data = candidate.get("data")
    source = data if isinstance(data, dict) else candidate
    for key in ("sessionId", "conversationId"):
        value = source.get(key)
        if isinstance(value, str) and value:
            yield value


def normalize_provider(provider):
    if not isinstance(provider, str) or not provider.strip():
        return ""
    return provider.strip().split("/", 1)[0]


# ---------------------------------------------------------------------------
# 镜像目录式会话文件（Claude Code、Antigravity）


def claude_session_relpaths(root: Path, session_id: str):
    """列出 root 下属于该会话的相对路径（镜像结构：projects/、file-history/ 等）。"""
    rels = []
    projects_dir = root / "projects"
    if projects_dir.is_dir():
        for project_dir in sorted(projects_dir.iterdir()):
            if not project_dir.is_dir():
                continue
            jsonl = project_dir / f"{session_id}.jsonl"
            if jsonl.is_file() or jsonl.is_symlink():
                rels.append(Path("projects") / project_dir.name / jsonl.name)
            session_dir = project_dir / session_id
            if session_dir.is_dir() and not session_dir.is_symlink():
                rels.append(Path("projects") / project_dir.name / session_dir.name)
    for aux_dir in CLAUDE_AUX_DIRS:
        candidate = root / aux_dir / session_id
        if candidate.is_dir() and not candidate.is_symlink():
            rels.append(Path(aux_dir) / session_id)
    for aux_dir, suffix in CLAUDE_AUX_FILES:
        candidate = root / aux_dir / f"{session_id}{suffix}"
        if candidate.is_file() or candidate.is_symlink():
            rels.append(Path(aux_dir) / candidate.name)
    return sorted(set(rels))


def antigravity_session_relpaths(root: Path, session_id: str):
    """列出 root 下属于该 Antigravity 会话的相对路径（conversations/、brain/）。"""
    rels = []
    for suffix in (".db", ".db-shm", ".db-wal"):
        rel = Path("conversations") / f"{session_id}{suffix}"
        candidate = root / rel
        if candidate.is_file() or candidate.is_symlink():
            rels.append(rel)
    brain_rel = Path("brain") / session_id
    candidate = root / brain_rel
    if candidate.is_dir() and not candidate.is_symlink():
        rels.append(brain_rel)
    return sorted(set(rels))


def claude_live_pids(session_id: str):
    """返回仍在运行该 Claude Code 会话的进程 PID 列表。"""
    live = []
    sessions_dir = CLAUDE_DIR / "sessions"
    if not sessions_dir.is_dir():
        return live
    for path in sessions_dir.glob("*.json"):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            continue
        if data.get("sessionId") != session_id:
            continue
        pid = data.get("pid")
        if not isinstance(pid, int) or pid <= 0:
            continue
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            continue
        except PermissionError:
            pass
        live.append(pid)
    return sorted(set(live))


def move_entry(src_root: Path, dst_root: Path, rel: Path, dry_run: bool):
    src = src_root / rel
    dst = dst_root / rel
    if dry_run:
        return
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.move(str(src), str(dst))


def remove_entry(root: Path, rel: Path):
    target = root / rel
    try:
        resolved_root = root.resolve()
        resolved_target = target.resolve()
    except OSError:
        resolved_root = root
        resolved_target = target
    if resolved_root not in resolved_target.parents:
        raise RuntimeError(f"拒绝删除预期目录之外的路径: {target}")
    if target.is_symlink() or target.is_file():
        target.unlink()
    elif target.is_dir():
        shutil.rmtree(target)


def apply_mirrored(provider, agent_id, session_id, archived, active_root, archive_root,
                   list_relpaths, live_pids_fn, dry_run, actions, errors):
    label = PROVIDER_LABELS.get(provider, provider)
    active_rels = list_relpaths(active_root, session_id)
    archived_rels = list_relpaths(archive_root, session_id)

    if archived:
        if not active_rels:
            if archived_rels:
                return "noop"
            record_action(
                actions, agent_id, provider, session_id, "warn",
                f"{label} 中找不到该会话（活跃和归档目录都不存在）",
            )
            return "warn"
        live_pids = live_pids_fn(session_id) if live_pids_fn else []
        if live_pids:
            record_action(
                actions, agent_id, provider, session_id, "warn",
                f"{label} 会话仍在运行（pid={live_pids}），本轮跳过归档",
            )
            return "warn"
        moved = []
        conflicts = []
        for rel in active_rels:
            if rel in archived_rels:
                conflicts.append(str(rel))
                continue
            try:
                move_entry(active_root, archive_root, rel, dry_run)
                moved.append(str(rel))
            except OSError as exc:
                errors.append(f"归档 {label} 会话 {session_id} 的 {rel} 失败: {exc}")
        if moved:
            verb = "would_archive" if dry_run else "archived"
            record_action(
                actions, agent_id, provider, session_id, verb,
                {"from": str(active_root), "to": str(archive_root), "paths": moved},
            )
        if conflicts:
            record_action(
                actions, agent_id, provider, session_id, "warn",
                f"归档目录已存在冲突路径，未覆盖: {conflicts}",
            )
        return "changed" if moved else "warn"

    # 活跃状态：如会话在归档目录中则移回。
    if not archived_rels:
        if active_rels:
            return "noop"
        record_action(
            actions, agent_id, provider, session_id, "warn",
            f"{label} 中找不到该会话（活跃和归档目录都不存在）",
        )
        return "warn"
    moved = []
    conflicts = []
    for rel in archived_rels:
        if rel in active_rels:
            conflicts.append(str(rel))
            continue
        try:
            move_entry(archive_root, active_root, rel, dry_run)
            moved.append(str(rel))
        except OSError as exc:
            errors.append(f"恢复 {label} 会话 {session_id} 的 {rel} 失败: {exc}")
    if moved:
        verb = "would_unarchive" if dry_run else "unarchived"
        record_action(
            actions, agent_id, provider, session_id, verb,
            {"from": str(archive_root), "to": str(active_root), "paths": moved},
        )
    if conflicts:
        record_action(
            actions, agent_id, provider, session_id, "warn",
            f"活跃目录已存在同名路径，未覆盖: {conflicts}",
        )
    return "changed" if moved else "warn"


def delete_mirrored_entries(provider, agent_id, session_id, roots_and_rels, dry_run, actions, errors, extra_paths=None):
    label = PROVIDER_LABELS.get(provider, provider)
    removed = list(extra_paths or [])
    for root, rels in roots_and_rels:
        for rel in rels:
            try:
                if not dry_run:
                    remove_entry(root, rel)
                removed.extend([str(root / rel)])
            except OSError as exc:
                errors.append(f"删除 {label} 会话 {session_id} 的 {root / rel} 失败: {exc}")
    if not removed:
        return "noop"
    verb = "would_delete" if dry_run else "deleted"
    record_action(actions, agent_id, provider, session_id, verb, {"paths": removed})
    return "changed"


def apply_claude(agent_id, session_id, archived, dry_run, actions, errors):
    return apply_mirrored(
        "claude", agent_id, session_id, archived, CLAUDE_DIR, CLAUDE_ARCHIVE_DIR,
        claude_session_relpaths, claude_live_pids, dry_run, actions, errors,
    )


def delete_claude(agent_id, session_id, dry_run, actions, errors):
    live_pids = claude_live_pids(session_id)
    if live_pids:
        record_action(
            actions, agent_id, "claude", session_id, "warn",
            f"Claude Code 会话仍在运行（pid={live_pids}），本轮跳过删除",
        )
        return "warn"
    active_rels = claude_session_relpaths(CLAUDE_DIR, session_id)
    archived_rels = claude_session_relpaths(CLAUDE_ARCHIVE_DIR, session_id)
    return delete_mirrored_entries(
        "claude", agent_id, session_id,
        ((CLAUDE_DIR, active_rels), (CLAUDE_ARCHIVE_DIR, archived_rels)),
        dry_run, actions, errors,
    )


def apply_antigravity(agent_id, session_id, archived, dry_run, actions, errors):
    return apply_mirrored(
        "antigravity", agent_id, session_id, archived, ANTIGRAVITY_CLI_DIR, ANTIGRAVITY_ARCHIVE_DIR,
        antigravity_session_relpaths, None, dry_run, actions, errors,
    )


def antigravity_summary_exists(session_id):
    if not ANTIGRAVITY_SUMMARIES_DB.is_file():
        return False
    try:
        con = sqlite3.connect(f"file:{ANTIGRAVITY_SUMMARIES_DB}?mode=ro", uri=True, timeout=5)
        try:
            row = con.execute(
                "SELECT 1 FROM conversation_summaries WHERE conversation_id = ?", (session_id,)
            ).fetchone()
        finally:
            con.close()
    except sqlite3.Error:
        return False
    return row is not None


def antigravity_delete_summary_row(session_id):
    con = sqlite3.connect(str(ANTIGRAVITY_SUMMARIES_DB), timeout=10)
    try:
        con.execute("DELETE FROM conversation_summaries WHERE conversation_id = ?", (session_id,))
        con.commit()
    finally:
        con.close()


def delete_antigravity(agent_id, session_id, dry_run, actions, errors):
    active_rels = antigravity_session_relpaths(ANTIGRAVITY_CLI_DIR, session_id)
    archived_rels = antigravity_session_relpaths(ANTIGRAVITY_ARCHIVE_DIR, session_id)
    extra = []
    if antigravity_summary_exists(session_id):
        summary_target = f"{ANTIGRAVITY_SUMMARIES_DB} [conversation_id={session_id}]"
        if dry_run:
            extra.append(summary_target)
        else:
            try:
                antigravity_delete_summary_row(session_id)
                extra.append(summary_target)
            except sqlite3.Error as exc:
                errors.append(f"删除 Antigravity 会话 {session_id} 的摘要行失败: {exc}")
    return delete_mirrored_entries(
        "antigravity", agent_id, session_id,
        ((ANTIGRAVITY_CLI_DIR, active_rels), (ANTIGRAVITY_ARCHIVE_DIR, archived_rels)),
        dry_run, actions, errors, extra_paths=extra,
    )


# ---------------------------------------------------------------------------
# Codex 会话


def codex_binary():
    return shutil.which("codex") or "/opt/homebrew/bin/codex"


def codex_thread_archived(session_id):
    """返回 True/False；线程不存在或数据库不可用时返回 None。"""
    if not CODEX_DB.is_file():
        return None
    try:
        con = sqlite3.connect(f"file:{CODEX_DB}?mode=ro", uri=True, timeout=5)
        try:
            row = con.execute(
                "SELECT archived FROM threads WHERE id = ?", (session_id,)
            ).fetchone()
        finally:
            con.close()
    except sqlite3.Error:
        return None
    if row is None:
        return None
    return bool(row[0])


def run_codex(args):
    env = os.environ.copy()
    env["CODEX_HOME"] = str(CODEX_HOME)
    proc = subprocess.run(
        [codex_binary(), *args],
        capture_output=True,
        text=True,
        timeout=120,
        env=env,
    )
    if proc.returncode != 0:
        message = (proc.stderr or proc.stdout or f"exit {proc.returncode}").strip()
        raise RuntimeError(message)
    return (proc.stdout or "").strip()


def apply_codex(agent_id, session_id, archived, dry_run, actions, errors):
    state = codex_thread_archived(session_id)
    if state is None:
        record_action(
            actions, agent_id, "codex", session_id, "warn",
            "Codex 中找不到该线程",
        )
        return "warn"
    if archived:
        if state:
            return "noop"
        if dry_run:
            record_action(actions, agent_id, "codex", session_id, "would_archive", "codex archive")
            return "changed"
        try:
            run_codex(["archive", session_id])
            record_action(actions, agent_id, "codex", session_id, "archived", "codex archive")
            return "changed"
        except (OSError, RuntimeError, subprocess.TimeoutExpired) as exc:
            errors.append(f"归档 Codex 会话 {session_id} 失败: {exc}")
            return "error"
    if not state:
        return "noop"
    if dry_run:
        record_action(actions, agent_id, "codex", session_id, "would_unarchive", "codex unarchive")
        return "changed"
    try:
        run_codex(["unarchive", session_id])
        record_action(actions, agent_id, "codex", session_id, "unarchived", "codex unarchive")
        return "changed"
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as exc:
        errors.append(f"取消归档 Codex 会话 {session_id} 失败: {exc}")
        return "error"


def delete_codex(agent_id, session_id, dry_run, actions, errors):
    state = codex_thread_archived(session_id)
    if state is None:
        return "noop"
    if dry_run:
        record_action(actions, agent_id, "codex", session_id, "would_delete", "codex delete --force")
        return "changed"
    try:
        run_codex(["delete", session_id, "--force"])
        if codex_thread_archived(session_id) is not None:
            raise RuntimeError("codex delete 执行后线程仍存在")
        record_action(actions, agent_id, "codex", session_id, "deleted", "codex delete --force")
        return "changed"
    except (OSError, RuntimeError, subprocess.TimeoutExpired) as exc:
        errors.append(f"删除 Codex 会话 {session_id} 失败: {exc}")
        return "error"


# ---------------------------------------------------------------------------
# 状态文件、锁与日志


def load_state():
    if not STATE_FILE.is_file():
        return None
    try:
        data = json.loads(STATE_FILE.read_text(encoding="utf-8"))
        if isinstance(data, dict) and isinstance(data.get("agents"), dict):
            return data
    except (OSError, json.JSONDecodeError) as exc:
        print(f"警告：无法读取状态文件 {STATE_FILE}: {exc}", file=sys.stderr)
    return None


def save_state(state):
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    tmp = STATE_FILE.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(state, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, STATE_FILE)


def append_log(payload):
    try:
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        if LOG_FILE.exists() and LOG_FILE.stat().st_size > 2 * 1024 * 1024:
            LOG_FILE.replace(LOG_FILE.with_suffix(".log.1"))
        with LOG_FILE.open("a", encoding="utf-8") as log:
            log.write(json.dumps(payload, ensure_ascii=False) + "\n")
    except OSError:
        pass


# ---------------------------------------------------------------------------
# 主流程


def sync(dry_run=False):
    started = time.time()
    actions = []
    errors = []
    warnings = []
    counts = defaultdict(int)

    agents, load_warnings = load_paseo_agents()
    warnings.extend(load_warnings)
    agent_sessions = {}
    current_refs = defaultdict(set)
    for agent_id, record in agents.items():
        sessions = extract_agent_sessions(record)
        agent_sessions[agent_id] = sessions
        for session in sessions:
            current_refs[(session["provider"], session["sessionId"])].add(agent_id)

    previous_state = load_state()
    previous_agents = previous_state.get("agents", {}) if previous_state else {}

    # 1. 上次同步时存在、现在已从 Paseo 消失的 Agent：删除对应 provider 会话。
    for agent_id in sorted(set(previous_agents) - set(agents)):
        previous = previous_agents.get(agent_id) or {}
        for session in previous.get("sessions", []):
            provider = normalize_provider(session.get("provider"))
            session_id = str(session.get("sessionId") or "")
            if not provider or not session_id:
                continue
            refs = current_refs.get((provider, session_id), set())
            if refs:
                record_action(
                    actions, agent_id, provider, session_id, "skip",
                    f"其他 Paseo Agent 仍引用该会话: {sorted(refs)}",
                )
                continue
            if provider == "claude":
                outcome = delete_claude(agent_id, session_id, dry_run, actions, errors)
            elif provider == "codex":
                outcome = delete_codex(agent_id, session_id, dry_run, actions, errors)
            elif provider == "antigravity":
                outcome = delete_antigravity(agent_id, session_id, dry_run, actions, errors)
            else:
                record_action(
                    actions, agent_id, provider, session_id, "warn",
                    f"不支持的 provider: {provider}，未删除",
                )
                outcome = "warn"
            counts[outcome] += 1

    # 2. 当前 Paseo Agent：让 provider 会话的归档状态与 Paseo 一致。
    unsupported = defaultdict(int)
    for agent_id in sorted(agents):
        record = agents[agent_id]
        archived = bool(record.get("archivedAt"))
        for session in agent_sessions[agent_id]:
            provider = session["provider"]
            session_id = session["sessionId"]
            if provider == "claude":
                outcome = apply_claude(agent_id, session_id, archived, dry_run, actions, errors)
            elif provider == "codex":
                outcome = apply_codex(agent_id, session_id, archived, dry_run, actions, errors)
            elif provider == "antigravity":
                outcome = apply_antigravity(agent_id, session_id, archived, dry_run, actions, errors)
            else:
                unsupported[provider] += 1
                outcome = "warn"
            counts[outcome] += 1
    for provider, count in sorted(unsupported.items()):
        record_action(
            actions, "*", provider, "*", "warn",
            f"不支持的 provider: {provider}，跳过 {count} 个会话",
        )
        counts["warn"] += count

    # 3. 写入新的快照（首次运行即建立基线，不执行删除）。
    if not dry_run and not errors:
        state = {
            "version": 1,
            "updatedAt": now_iso(),
            "agents": {
                agent_id: {
                    "provider": record.get("provider"),
                    "title": record.get("title"),
                    "archivedAt": record.get("archivedAt"),
                    "sessions": agent_sessions[agent_id],
                    "seenAt": now_iso(),
                }
                for agent_id, record in agents.items()
            },
        }
        save_state(state)

    summary = {
        "ok": not errors,
        "dryRun": dry_run,
        "firstRun": previous_state is None,
        "paseoAgents": len(agents),
        "providerSessions": sum(len(v) for v in agent_sessions.values()),
        "counts": dict(sorted(counts.items())),
        "actions": actions,
        "warnings": warnings,
        "errors": errors,
        "durationMs": int((time.time() - started) * 1000),
        "finishedAt": now_iso(),
    }
    if not dry_run:
        append_log(summary)
    return summary


def format_human(summary):
    lines = []
    mode = "（演练，未写入）" if summary["dryRun"] else ""
    status = "成功" if summary["ok"] else "有错误"
    lines.append(
        f"Paseo 会话状态同步{mode}：{status}；"
        f"Paseo Agent {summary['paseoAgents']} 个，会话 {summary['providerSessions']} 个"
    )
    if summary["firstRun"]:
        lines.append("首次运行：建立基线，不删除任何 provider 会话")
    if summary["actions"]:
        for item in summary["actions"]:
            detail = item["detail"]
            if not isinstance(detail, str):
                detail = json.dumps(detail, ensure_ascii=False)
            lines.append(
                f"- [{item['action']}] {item['provider']} {item['sessionId']} "
                f"(agent {item['agentId']}): {detail}"
            )
    else:
        lines.append("无需要执行的变更")
    for warning in summary["warnings"]:
        lines.append(f"警告：{warning}")
    for error in summary["errors"]:
        lines.append(f"错误：{error}")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="同步 Paseo Agent 与 Claude Code / Codex 会话状态")
    parser.add_argument("--dry-run", action="store_true", help="只输出将要执行的操作，不修改文件")
    parser.add_argument("--json", action="store_true", help="以 JSON 输出结果")
    args = parser.parse_args()

    STATE_DIR.mkdir(parents=True, exist_ok=True)
    lock_handle = LOCK_FILE.open("w")
    try:
        fcntl.flock(lock_handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        message = {"ok": True, "skipped": "another sync is running"}
        print(json.dumps(message, ensure_ascii=False) if args.json else "已有同步任务在运行，本次跳过")
        return 0
    try:
        summary = sync(dry_run=args.dry_run)
    finally:
        fcntl.flock(lock_handle, fcntl.LOCK_UN)
        lock_handle.close()

    print(json.dumps(summary, ensure_ascii=False, indent=2) if args.json else format_human(summary))
    return 0 if summary["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
