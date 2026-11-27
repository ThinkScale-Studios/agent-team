# agent-team

One command that sets up a Windows machine and starts a team of [Claude Code](https://claude.com/claude-code) agents in [herdr](https://herdr.dev).

## Install

In a normal PowerShell (not "Run as administrator"):

```powershell
irm https://raw.githubusercontent.com/ThinkScale-Studios/agent-team/main/install.ps1 | iex
```

## Use

| Command | What it does |
|---|---|
| `team` | Installs missing tools, gets the latest code, runs your commands, starts your agents |
| `team check` | Shows what `team` would do, without changing anything |
| `team leave` | Lists uncommitted changes, unpushed commits and stashes before you switch computers |

The first run creates `%USERPROFILE%\.team.json` from the example and opens it. Edit it, then run `team` again. `team` is safe to run repeatedly.

## Config

| Key | Meaning |
|---|---|
| `root` | Folder that holds your repos. `~` is your user folder |
| `tools` | Commands that must exist, each with a `winget` package or an `https` install `script` |
| `githubScopes` | Extra GitHub CLI scopes to request at sign-in, such as `project` |
| `repos` | `clone` (`owner/name` or a git URL) and `folder` |
| `worktrees` | `repo` (a folder above) and `folder` for each extra worktree |
| `docker` | `true` starts Docker Desktop if it is not running |
| `dotnetSecrets` | `project` and `values` for .NET user secrets. `<random>` generates a key. Existing values are kept |
| `run` | `folder` and PowerShell `command`, run in order every time |
| `plugins` | `marketplaces`, `names` and the `folders` to install Claude Code plugins in |
| `agents` | `name`, `folder`, Claude Code `args` and optional `env` variables. Each agent gets its own herdr tab. If herdr restores one without its `args`, `team` restarts it with them and keeps the conversation |

## Safety

- Your config can run any command. Only use a config you wrote or have read.
- Keep real passwords and API keys out of any config you share.
- Install scripts ask before they run. `winget` shows license terms for you to accept.
- Updates only fast-forward. Folders with uncommitted or unpushed work are left alone.
- Agents get only the permissions you put in `args`. Think before adding `--allowedTools`.

## Not covered

Sign-ins for Claude Code and Tailscale, Windows long paths, and phone access are manual.
