# agent-run-sh

[简体中文](README.zh-CN.md) · [Quick start](#quick-start) · [For coding agents](#instructions-for-coding-agents) · [Dispatch](#dispatch-and-arguments) · [Extending](#extending-runsh) · [Shortcuts](#interactive-shortcuts) · [Upgrading](#upgrading)

Give coding agents, CI, and teammates one predictable place to discover and run project commands. Each project commits a single executable `run.sh`: a Bash function defines a command, and its adjacent comment supplies the help text. There is no separate command registry.

```bash
./run.sh --list --tsv      # Machine-readable command index (no need to read the whole script)
./run.sh check_app         # Run an exact command
./run.sh check_app -p   # Forward -p unchanged to the command
```

### Why `agent-run-sh`?

- **No extra task runner**: Commit one `run.sh` to your repo. Teammates, CI, and agents run it with Bash 4+, awk and standard Unix utilities. No `just`, `task`, `make`, or cloning this repository required.
- **Built for coding agents**: `--list --tsv` lists commands; a `# --- AI insert` anchor lets agents add commands without reading the whole file; successful dispatch adds no output to either stream.
- **Deterministic by default**: Direct `./run.sh` calls never guess a command from a partial name. For interactive terminal use, the optional `r` wrapper lets you type `r cap` to run `check_app`.
- **Single source of truth**: Plain Bash functions with adjacent comments—no custom DSL or separate help table to keep in sync.

## Quick start

Requires **Bash 4+**, `awk`, and standard Unix utilities on `PATH`. On macOS, check `bash --version`—the system `/bin/bash` is 3.2, so install a newer one first (e.g. `brew install bash`).

From the root of a project you trust:

```bash
git clone https://github.com/Zeroman/agent-run-sh.git "$HOME/agent-run-sh"
bash "$HOME/agent-run-sh/shell/manage.sh" gen
```

`gen` creates `./run.sh` (without overwriting an existing one). The generated file is a copy of the standalone [run.sh](run.sh) template. See [example commands](examples/commands.sh). For setup, use `r gen` and `r update` after installing the wrapper, or `bash "$HOME/agent-run-sh/shell/manage.sh" gen` and `bash "$HOME/agent-run-sh/shell/manage.sh" update` without it. For day-to-day work you only edit the **`User-defined Commands`** section near the top of a new script.

Add a command below the `# --- AI insert` marker (before `# --- Launcher internals ---` in new scripts):

```bash
cmd_check_app() { # Check Bash syntax and print forwarded arguments.
    bash -n ./run.sh || return 1
    printf 'Syntax OK\n'
    for arg in "$@"; do printf 'arg=<%s>\n' "$arg"; done
}
```

Verify discovery and execution:

```console
$ ./run.sh --list --tsv
type	name	alias	line	invocation	description
command	check_app		87	./run.sh check_app	Check Bash syntax and print forwarded arguments.

$ ./run.sh check_app -p "two words"
Syntax OK
arg=<-p>
arg=<two words>
```

**Optional short aliases**: By default, write help text only. If you want a shorter name, replace just the first line of the function above:

```bash
cmd_check_app() { # ca -> Check Bash syntax and print forwarded arguments.
```

Now both `./run.sh check_app` and `./run.sh ca` work. Command names and aliases must be unique, and an alias must never reuse any command name (including its own—do not write `cmd_env() { # env -> ... }`).

Commit `./run.sh` with your project. Teammates can run it without cloning this repository.

## Instructions for coding agents

Drop this snippet into your project's `AGENTS.md`:

```text
In a trusted project, run ./run.sh --list --tsv from the repository root.
Read the header. Use line to locate declarations. Replace NAME or PATH in
invocation with the actual suffix or path. Do not eval the listing.
Use --target=prod, --flag or --no-flag before the command for launcher defaults.
Pass tool options after the command without adding a separator.
Edit functions in place. Add cmd_<name>() below the AI insert marker.
Validate edits with ./run.sh --check.
```

`./run.sh --list` and `./run.sh --list --tsv` produce the same six tab-separated
columns with a header. Keep empty fields. The built-in help command is excluded.

| type | name | alias | line | invocation | description |
| --- | --- | --- | --- | --- | --- |
| command | build | b | 90 | `./run.sh build` | Build |
| handler | test_ | | 78 | `./run.sh test_NAME` | Test suite |
| route | tests/ | | 74 | `./run.sh tests/PATH` | run_pytest |

Line numbers are one-based and point to the declaration or route registration.
Example numbers vary by file. Use `./run.sh --list --tsv build` to match a literal
substring of a name or alias, case-sensitively. No matches leave just the header.

Direct `--list`, `help`, `--help` and `--check` calls skip project setup in this
template. Checks cover Bash syntax, command and alias conflicts, and literal
route targets. This line-based scanner can miss dynamic registrations or report
conditional definitions and examples inside heredocs.

**Untrusted repositories** can change any part of their launcher. Read it as
text first. If you have a separate trusted copy, use that copy to inspect the
target without executing it.

```bash
bash "$HOME/agent-run-sh/run.sh" --inspect ./run.sh
```

## Dispatch and arguments

| Invocation | Behavior |
| --- | --- |
| `./run.sh help` | Show project commands, prefix handlers and routes. |
| `./run.sh --help` | Include launcher usage and options. |
| `./run.sh --target=prod check_app` | Set the Bash variable `target=prod` before running the command. |
| `./run.sh check_app --verbose -p` | Forward both flags unchanged to `cmd_check_app`. |
| `./run.sh test_unit -k smoke` | Sample prefix handler `run_test_handler` receives `unit -k smoke`. |
| `./run.sh tests/foo -p plug` | Sample path route receives `tests/foo` and all trailing arguments unchanged. |

**Key rules**:
- **Resolution order**: Registered path routes → exact command name or alias → prefix handlers. When multiple paths or handlers match, the longest prefix wins. Unknown commands exit nonzero.
- Before the command, `--key=value` assigns a value, `--flag` sets true and `--no-flag` sets false. A bare flag never consumes the next word.
- Commands, handlers and routes receive all trailing arguments literally, including `--`, `-p` and `pause`. Direct calls reject leading `-p` and `pause` without prompting.

> [!NOTE]
> New projects start with empty route and handler sections. The last two examples require the definitions below. Updating an existing script preserves its registered routes and handlers.

## Extending `run.sh`

Add the handlers you need in the marked sections. Edit existing definitions in place to avoid registering a route twice.

- **Prefix handlers** (`# --- Prefix Handlers ---`): Group related commands under one prefix.
  ```bash
  run_test_handler() { # Run test suites: test_<suite>
      pytest "tests/$1" "${@:2}"
  }
  # ./run.sh test_unit -k smoke  ->  run_test_handler unit -k smoke
  ```
- **Path routes** (`# --- Path Routes ---`): Dispatch path-like arguments directly (prefix must end with `/`).
  ```bash
  run_pytest() { pytest "$@"; }
  add_path_route "tests/" run_pytest
  # ./run.sh tests/foo -k smoke  ->  run_pytest tests/foo -k smoke
  ```
- **Shared defaults** (`# --- User Default Params ---`): Define fallback variables in `_internal_init_default_params()`. CLI flags like `--target=prod` are applied first and override these defaults.
  ```bash
  _internal_init_default_params() {
      : "${target:=demo}"
  }
  ```
- **Symlink shortcuts**: Symlinking `run.sh` to a command name (e.g. `ln -s run.sh check_app`) lets you invoke `./check_app` as shorthand for `./run.sh check_app`.

## Interactive shortcuts

After cloning as shown above, run the installer once. It uses `$SHELL` to select `~/.bashrc` or `${ZDOTDIR:-$HOME}/.zshrc` for the current user. Override the choice with `--shell bash` or `--shell zsh`. No sudo is needed. By default, the installer copies the required files to `~/.local/share/agent-run-sh` (or `$XDG_DATA_HOME/agent-run-sh` when `XDG_DATA_HOME` is absolute) and points the startup file at that copy, so the checkout can be moved or removed afterward. Re-running the installer refreshes the copy. Developers who want the install location to follow this checkout can pass `--link` to create a symlink at that path instead (copy is the default; running without `--link` switches back to a copy).

```bash
"$HOME/agent-run-sh/install.sh"
```

The installer leaves unrecognized directories and links untouched. Keep the checkout outside the install directory. Open a new terminal to use the shortcuts. For immediate use or the uninstall command below, set `run_sh_dir` in the current terminal.

```bash
case ${XDG_DATA_HOME:-} in
    /*) run_sh_dir="$XDG_DATA_HOME/agent-run-sh" ;;
    *)  run_sh_dir="$HOME/.local/share/agent-run-sh" ;;
esac
source "$run_sh_dir/shell/r.sh"
```

- `r inspect [FILE]` inspects a script as text, defaulting to `./run.sh`. You can also use `bash "$run_sh_dir/shell/inspect.sh" ./run.sh`.
- `r -p deploy` or `r pause deploy` asks before execution. Put the confirmation option first.
- `r gen` creates `run.sh` in the current directory and leaves existing files alone.
- `r update` refreshes the current project's launcher from the installed template.
- `r` shows project help and `r <command>` runs a command. For project commands named `gen` or `update`, use `./run.sh gen` or `./run.sh update`.
- To uninstall, run `"$run_sh_dir/install.sh" --uninstall` with the same shell selection. If `XDG_DATA_HOME` has changed, set `run_sh_dir` to the original installation path. The installed script locates its registration there. This removes the selected startup entry. The installer removes the managed copy or link only after the last registered startup entry is uninstalled. The checkout and project scripts stay in place.

From a project root, try `r cap`:
- **Matching rule**: Matches prefixes of underscore-separated segments (`c` + `ap` → `check_app`), only when normal dispatch misses.
- **Unambiguous only**: A single match runs immediately; multiple matches are printed to `stderr` and fail. Adding commands can change which shortcuts match, so keep automation on full names or explicit aliases.
- **Isolation & compatibility**: Runs `./run.sh` in a separate Bash process so project code never pollutes your interactive shell. Older scripts without the `# run-sh: shortcut-v1` header run directly with their original behavior.

> [!NOTE]
> Existing aliases and functions named `r` take precedence. Rename them before loading `shell/r.sh`. In zsh, use `builtin r` for history replay.

## Upgrading

Migrate callers before upgrading. Change `./run.sh --target prod build -- --force` to `./run.sh --target=prod build --force`. Move options that set global variables before the command. Remove any `--` injected by project code for the old parser. Use full command names, read the six-column header and move confirmation to the interactive wrapper or the business command itself.

With the interactive wrapper loaded and a clean working tree, run from your project root:

```bash
git -C "$HOME/agent-run-sh" pull --ff-only
"$HOME/agent-run-sh/install.sh"
r update
git diff -- run.sh
./run.sh --check
```

`update` rewrites the launcher internals and entrypoint while preserving your project's commands and sections. Existing scripts keep their initialization order, so the project section may still be near the end. New scripts leave `target` and `target_dir` unset unless configured. Review `git diff` before committing. For very old scripts without recognized section markers, generate a fresh `run.sh` in a separate directory and migrate your commands manually.
