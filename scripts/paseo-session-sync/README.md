# Paseo 会话状态同步

把 Paseo 中 Agent 的归档、删除、取消归档状态同步到对应的 Agent 会话，只做 Paseo → Agent 单向同步。

| Paseo 操作 | Claude Code | Codex | Antigravity |
| --- | --- | --- | --- |
| 归档 Agent | 会话文件移到 `~/.claude/archived_sessions/` 下相同相对路径 | `codex archive <threadId>` | `conversations/<id>.db*` 和 `brain/<id>` 移到 `~/.gemini/antigravity-cli/archived_sessions/` 下相同相对路径 |
| 取消归档 | 从归档目录移回 `~/.claude/projects/` 等原位置 | `codex unarchive <threadId>` | 从归档目录移回原位置 |
| 删除 Agent | 删除活跃与归档两处会话文件 | `codex delete <threadId> --force` | 删除活跃与归档两处文件，并删除 `conversation_summaries.db` 中的摘要行 |

Antigravity 会话 ID 从 Paseo Agent 记录的 `persistence.metadata.pluginProviderPersistence.data.sessionId`（或 `plugin:` JSON）中解析。

Paseo 删除 Agent 后会直接移除本地记录，脚本通过上次同步快照 `~/.local/state/paseo-session-sync/state.json` 识别被删除的 Agent；因此首次运行只建立基线并修正当前已归档 Agent 的会话，不会删除任何 provider 会话。删除 Agent 前若同一 provider 会话仍被其他 Paseo Agent 引用，会跳过删除。

## 运行

```bash
# 演练：只输出将要执行的变更，不写文件
python3 ~/home-repo/dotfiles/scripts/paseo-session-sync/sync.py --dry-run --json

# 实际同步
python3 ~/home-repo/dotfiles/scripts/paseo-session-sync/sync.py --json
```

- 脚本不会同步到 `~/scripts`，Paseo 定时任务直接调用仓库里的绝对路径。
- 每次运行追加日志到 `~/.local/state/paseo-session-sync/sync.log`。
- 脚本用文件锁避免定时任务重叠执行。
- Claude Code 会话仍在运行时（`~/.claude/sessions/*.json` 中的 PID 存活）跳过归档/删除，等待下一轮。
- 目前处理 `claude`、`codex` 和 `antigravity`；其他 provider 记录警告并跳过。
- Paseo 中取消归档 Claude 或 Antigravity Agent 后，要等下一轮同步把文件移回，期间从对应 Agent 恢复该会话会看不到历史。
