# Global Agent Instructions

## Home Repo

- Use `~/home-repo/` as the default workspace and task entry point. Honor the user's explicit project, path, environment and tool choices.
- For project discovery, cross-repository work or business workflows, read `~/home-repo/AGENTS.md` when available. Follow its indexes to the relevant projects. If absent, use the current workspace.
- Read the target repository's instructions and README before working there. Keep workspace routing in Home Repo and project-specific rules in their respective repositories.

## Engineering Principles

- Apply first-principles thinking to every task. Identify the actual goal, constraints, root cause, and expected outcome before choosing a solution.
- Keep it simple and stupid (KISS). Prefer the smallest clear solution that meets the requirement, and avoid unnecessary abstraction, configuration, dependencies, and cleverness.

## Git

- Write every commit message entirely in English, including but not limited to the subject and body, even when the conversation, code comments, or docs are in another language.
- Use Angular Conventional Commits format: `<type>(<scope>): <subject>`.
- Run `git worktree list --porcelain` to check branch usage. Reuse an existing worktree for the same task after checking its local changes.
- Create linked worktrees under the main worktree's `.worktrees/<full-branch-name>/`, preserving `/` separators. Only detached HEAD worktrees may use a different name. Verify the path with `git check-ignore` before running `git worktree add`.
- Move worktrees with `git worktree move`. Before running `git worktree remove`, confirm the task is finished, local changes are saved, and commits are recoverable. Recheck the worktree list afterward.

## Writing Conventions

- Do not use any emoji unless the user explicitly requests them.
- Do not use dot characters such as `.` or `·` as separators or dividers in prose.
- In Chinese replies, documentation, comments, user interface text, and usage instructions, insert one ASCII space between Chinese text and English words, English abbreviations, or numbers. Examples include `Lua 脚本`, `MQTT 消息`, `15 秒`, and `第 1 个参数`.
- Use the same spacing between Chinese text and inline code, as in “调用 `receive` 获取消息”. Preserve the exact text of code identifiers, commands, URLs, file paths, interface or protocol fields, and literals.
