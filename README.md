# agent-run-sh

[简体中文](README.zh-CN.md) · [Interactive shortcuts](#interactive-shortcuts) · [Upgrading](#upgrading)

Give coding agents, CI and teammates one place to find and run project commands.
Each project keeps a single executable `run.sh`. A Bash function defines the command,
and its comment supplies the help text. There is no separate command registry.

```bash
./run.sh --list --tsv      # Discover commands without reading the whole script
./run.sh check_app         # Run an exact command
./run.sh check_app -- -p   # Pass -p to the command
```

Direct calls never guess a command from a partial name. In your terminal, the
optional `r` wrapper can resolve a shortcut like `r cap` to `check_app`.

## Quick start

Use Bash 4+ on your PATH, awk and standard Unix utilities. On macOS, check
`bash --version` because the system Bash may be too old. Run these commands
from the root of a project you trust.

```bash
git clone https://github.com/Zeroman/agent-run-sh.git "$HOME/agent-run-sh"
"$HOME/agent-run-sh/run.sh" gen
```

`gen` creates `./run.sh` and leaves an existing file alone. In the generated
file, add this function below the **AI insert** marker near the end, before
**Script Entrypoint**.

```bash
cmd_check_app() { # ca -> Check Bash syntax and print forwarded arguments.
    bash -n ./run.sh || return 1
    printf 'Syntax OK\n'
    for arg in "$@"; do printf 'arg=<%s>\n' "$arg"; done
}
```

```console
$ ./run.sh check_app -- -p "two words"
Running cmd_check_app...
Syntax OK
arg=<-p>
arg=<two words>
```

`./run.sh ca` invokes the same function. Drop `ca ->` for a command without
an alias. Keep command names and aliases unique. Commit the generated script
with your project. Teammates do not need this repository to run it.

## Instructions for coding agents

You can put this in your project's `AGENTS.md`.

```text
Run project commands from the repository root.
Use ./run.sh --list --tsv to discover commands and ./run.sh help for routes.
Use full command names. Put -- before flags intended for the underlying tool.
Edit existing cmd_<name>() functions in place. Add new ones at the AI insert
marker near EOF. Check edits with bash -n run.sh and ./run.sh help.
```

The TSV listing contains one row per ordinary command, without a header.
The columns are **name**, **alias**, **description**. Empty fields stay empty.
Split on literal tabs. Help and discovery execute the script's top-level setup,
so inspect unfamiliar projects before running them.

## Dispatch and arguments

| Invocation | Behavior |
| --- | --- |
| `./run.sh help` | Show commands, prefix handlers and path routes. |
| `./run.sh --target=prod check_app` | Set the Bash variable `target` before the command runs. |
| `./run.sh check_app -- --verbose -p` | Forward both flags unchanged. |
| `./run.sh test_unit -- -k smoke` | The sample `run_test_handler` receives `unit -k smoke`. |
| `./run.sh tests/foo -p plug` | The sample path route receives the path and all trailing arguments. |

A registered path wins first, followed by exact names or aliases and then
prefix handlers. The longest matching path or handler prefix wins. Unknown
commands return a nonzero status. The template includes demo routes and
handlers. Review them before use, particularly `dc_`, which calls Docker.

Use `--flag=true` for booleans. A bare `--flag` can consume the next word,
including a command name. Before `--`, the launcher reserves `-p` and `pause`
for confirmation on ordinary commands only. After a routed path all arguments
are forwarded.

## Interactive shortcuts

Add this line to `~/.bashrc` or `~/.zshrc` and load it in your current shell.

```bash
source "$HOME/agent-run-sh/shell/r.sh"
```

From the project root, try `r cap`. The matcher uses prefixes of underscore-separated
segments, so `c` + `ap` matches `check_app`. It runs only after normal dispatch
misses. One match runs immediately. Multiple matches are listed on stderr and
return a failure status. Adding commands can change which shortcuts match.

The wrapper loads the project in a separate Bash process. Scripts without the
`shortcut-v1` header run directly with their original behavior. In zsh, `r`
shadows history replay. Use `builtin r` for that, or run `unfunction r` after
loading the wrapper and use `run_shortcut` instead.

## Upgrading

Formerly **fast_cmd_bash**. Replace partial names in automation with full
commands or explicit aliases before upgrading. Direct `./run.sh` calls no
longer perform fuzzy matching.

Start with a clean working tree. For a generated script with compatible section
markers, run these commands from its project root.

```bash
git -C "$HOME/agent-run-sh" pull --ff-only
"$HOME/agent-run-sh/run.sh" update
git diff -- run.sh
bash -n run.sh && ./run.sh help
```

The updater rewrites the launcher and entrypoint. Review the diff before
committing. For early scripts without recognized markers, generate a fresh
template in a separate directory and migrate your commands manually.
