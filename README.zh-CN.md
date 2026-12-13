# agent-run-sh

[English](README.md) · [快速开始](#快速开始) · [给编码 Agent 的指引](#给编码-agent-的指引) · [调用规则](#调用规则) · [进阶扩展](#进阶扩展) · [终端缩写](#终端缩写) · [升级旧项目](#升级旧项目)

让编码 Agent、CI 和团队成员从同一个确定性入口查找和执行项目命令。每个项目只需提交一个可执行的 `run.sh`：写一个 Bash 函数就能新增命令，旁边的注释自动成为帮助信息，无需维护单独的命令清单。

```bash
./run.sh --list --tsv      # 机器可读的命令列表（不用读完整个脚本）
./run.sh check_app         # 按完整名称执行
./run.sh check_app -- -p   # 将 -p 原样传给命令
```

### 为什么用 `agent-run-sh`？

- **无需额外任务运行器**：只需把一个 `run.sh` 提交到项目仓库。队友、CI 和 Agent 可用 Bash 4+、awk 和常用 Unix 工具运行，无需安装 `just`、`task`、`make`，也无需克隆本仓库。
- **为编码 Agent 优化**：`--list --tsv` 直接列出命令；文件内置 `# --- AI insert` 锚点，Agent 新增命令时无需通读全文；启动器提示输出到 `stderr`，保证命令 `stdout` 纯净可管道化。
- **默认严格确定**：直接调用 `./run.sh` 不会根据缩写猜测命令，避免误执行。终端交互时，可选加载 `r` 包装函数，用 `r cap` 快速调用 `check_app`。
- **就近维护**：命令和帮助写在一起，改函数时可以一并更新说明。

## 快速开始

需要 `PATH` 中有 **Bash 4+**、`awk` 和常用 Unix 工具。macOS 自带的 `/bin/bash` 是 3.2 版本，请先用 `bash --version` 检查，必要时安装新版（例如 `brew install bash`）。

在你信任的项目根目录执行：

```bash
git clone https://github.com/Zeroman/agent-run-sh.git "$HOME/agent-run-sh"
"$HOME/agent-run-sh/run.sh" gen
```

`gen` 会在当前目录生成 `./run.sh`（若文件已存在则不会覆盖）。生成的文件前半段是自包含的启动器框架，日常维护只需关注末尾的 **`User-defined Commands`** 区域。

在 `# --- AI insert` 标记下方（`# --- Script Entrypoint ---` 之前）加入一个命令：

```bash
cmd_check_app() { # 检查 Bash 语法并打印收到的参数。
    bash -n ./run.sh || return 1
    printf 'Syntax OK\n'
    for arg in "$@"; do printf 'arg=<%s>\n' "$arg"; done
}
```

验证发现与执行：

```console
$ ./run.sh --list --tsv
help		Show commands, handlers, path routes, and usage notes.
check_app		检查 Bash 语法并打印收到的参数。

$ ./run.sh check_app -- -p "two words"
Running cmd_check_app...
Syntax OK
arg=<-p>
arg=<two words>
```

**可选短别名**：默认只写说明即可。如果确实需要短名，只需将上面函数的首行替换为以下内容：

```bash
cmd_check_app() { # ca -> 检查 Bash 语法并打印收到的参数。
```

之后 `./run.sh check_app` 和 `./run.sh ca` 都能执行。命令名和别名必须唯一，且别名不能与任何命令名相同（包括自身——不要写 `cmd_env() { # env -> ... }`）。

把 `./run.sh` 提交到项目仓库后，其他人无需克隆本仓库即可直接运行。

## 给编码 Agent 的指引

可以把下面这段放进项目的 `AGENTS.md`：

```text
在项目根目录执行命令。先用 ./run.sh --list --tsv 查找命令，
用 ./run.sh help 查看路径路由和前缀处理器。使用完整命令名，
普通命令和前缀处理器用 -- 分隔底层参数。路径路由直接在路径后传参。
修改命令时直接定位 cmd_<name>()，新增命令放在文件末尾 `# --- AI insert` 标记下方。
默认只写说明注释（`# 说明`），确需更短名称时再加 `# <别名> ->`。
改完执行 `bash -n run.sh` 和 `./run.sh help`。
```

**TSV 输出格式**：
- 每行一个普通命令，无表头。
- 按制表符分隔三列：**命令名、别名、说明**（缺失字段留空）。

> [!WARNING]
> 执行 `./run.sh help` 或 `./run.sh --list --tsv` 也会运行脚本的顶层初始化逻辑。遇到陌生仓库时，请先审查 `run.sh` 再执行。

## 调用规则

| 调用 | 行为 |
| --- | --- |
| `./run.sh help` | 列出命令、前缀处理器、路径路由及用法说明。 |
| `./run.sh --target=prod check_app` | 执行命令前设置 Bash 变量 `target=prod`。 |
| `./run.sh check_app -- --verbose -p` | 将两个选项原样传给 `cmd_check_app`。 |
| `./run.sh test_unit -- -k smoke` | 示例前缀处理器 `run_test_handler` 收到 `unit -k smoke`。 |
| `./run.sh tests/foo -p plug` | 示例路径路由收到 `tests/foo` 及后续所有参数（原样转发）。 |

**核心规则**：
- **匹配优先级**：已注册的路径路由 → 精确命令名或别名 → 前缀处理器。多个路径或处理器匹配时，最长前缀优先。未知命令返回非零退出码。
- **布尔选项**：建议写成 `--flag=true`（设为 false 用 `--no-flag`）。单写 `--flag` 会消耗后面的非选项参数，可能把命令名当成值。
- **参数分隔符（`--`）**：`--` 之后的参数全部原样转发。`--` 之前的 `-p` 和 `pause` 被启动器保留，用于执行前确认（仅对普通 `cmd_*` 命令生效）。路径路由匹配后，路径之后的所有参数始终原样转发。

> [!WARNING]
> 新生成的模板自带示例路径路由和前缀处理器，特别是会直接调用 `docker` 的 `dc_`。提交前请检查或清理不需要的示例。

## 进阶扩展

除了普通的 `cmd_<name>()` 函数，可在模板中修改以下已有示例。请替换对应的定义，避免重复注册路径。

- **前缀处理器**（`# --- Prefix Handlers ---`）：用同一前缀归类一组命令（`run_cmd_handler` 为保留名）。
  ```bash
  run_test_handler() { # 运行测试套件：test_<suite>
      pytest "tests/$1" "${@:2}"
  }
  # ./run.sh test_unit -- -k smoke  ->  run_test_handler unit -k smoke
  ```
- **路径路由**（`# --- Path Routes ---`）：直接分派路径形式的参数（前缀必须以 `/` 结尾）。
  ```bash
  run_pytest() { pytest "$@"; }
  add_path_route "tests/" run_pytest
  # ./run.sh tests/foo -k smoke  ->  run_pytest tests/foo -k smoke
  ```
- **共享默认参数**（`# --- User Default Params ---`）：在 `_internal_init_default_params()` 中设置默认值。命令行传入的 `--target=prod` 会先赋值并覆盖默认值。
  ```bash
  _internal_init_default_params() {
      : "${target:=demo}"
  }
  ```
- **软链接快捷方式**：把 `run.sh` 软链接为命令名（如 `ln -s run.sh check_app`），即可直接用 `./check_app` 等效执行 `./run.sh check_app`。

## 终端缩写

完成上面的克隆后，运行一次安装脚本。它根据 `$SHELL` 选择当前用户的 `~/.bashrc` 或 `${ZDOTDIR:-$HOME}/.zshrc`。也可加 `--shell bash` 或 `--shell zsh` 指定目标。无需 sudo。

```bash
"$HOME/agent-run-sh/install.sh"
```

新开终端即可使用。想在当前终端立即试用，可执行 `source "$HOME/agent-run-sh/shell/r.sh"`。安装后请保留克隆目录，配置会直接加载其中的脚本。

- `r` 查看当前项目帮助，`run_shortcut` 是完整入口。如果已有名为 `r` 的别名或函数，请用 `run_shortcut`，原来的 `r` 仍然生效。
- 如果尚无 `run_sh` 命令，安装后可用 `run_sh gen` 生成项目脚本，或用 `run_sh update` 更新已有脚本。
- 卸载时运行 `"$HOME/agent-run-sh/install.sh" --uninstall`。如果安装时指定了 shell，卸载时也传入相同选项。只移除安装器管理的配置，不删除项目脚本或克隆目录。

在项目根目录试试 `r cap`：
- **匹配规则**：按下划线分段取前缀（`c` + `ap` → `check_app`），仅在常规分派未命中时生效。
- **避免歧义**：唯一候选立即执行；多个候选会列到 `stderr` 并返回失败。增删命令可能改变缩写结果，因此脚本和自动化请始终使用完整命令名或明确别名。
- **进程隔离与兼容**：在独立 Bash 进程中加载 `./run.sh`，不会污染当前交互式 shell。文件头没有 `# run-sh: shortcut-v1` 标记的旧脚本按原方式直接执行。

> [!NOTE]
> 在 `zsh` 中，若没有自定义的同名别名或函数，`r` 会覆盖内置的历史重放命令。仍可通过 `builtin r` 调用，或在加载 `shell/r.sh` 后执行 `unfunction r`，改用 `run_shortcut`。

## 升级旧项目

本仓库原名 **fast_cmd_bash**。新版 `./run.sh` 不再自动执行模糊匹配，升级前请先把 CI 和自动化脚本中的缩写替换为完整命令名或明确别名。

确认工作区干净后，在项目根目录执行：

```bash
git -C "$HOME/agent-run-sh" pull --ff-only
"$HOME/agent-run-sh/run.sh" update
git diff -- run.sh
bash -n run.sh && ./run.sh help
```

`update` 会重写公共启动器框架和入口，同时保留项目自定义命令与分段。提交前请用 `git diff` 检查差异。早期脚本若缺少可识别的分段标记，请先在其他目录生成新模板，再手动迁移项目命令。
