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
- **为编码 Agent 优化**：`--list --tsv` 直接列出命令；文件内置 `# --- AI insert` 锚点，Agent 新增命令时无需通读全文；正常执行时启动器不额外输出日志。
- **默认严格确定**：直接调用 `./run.sh` 不会根据缩写猜测命令，避免误执行。终端交互时，可选加载 `r` 包装函数，用 `r cap` 快速调用 `check_app`。
- **就近维护**：命令和帮助写在一起，改函数时可以一并更新说明。

## 快速开始

需要 `PATH` 中有 **Bash 4+**、`awk` 和常用 Unix 工具。macOS 自带的 `/bin/bash` 是 3.2 版本，请先用 `bash --version` 检查，必要时安装新版（例如 `brew install bash`）。

在你信任的项目根目录执行：

```bash
git clone https://github.com/Zeroman/agent-run-sh.git "$HOME/agent-run-sh"
bash "$HOME/agent-run-sh/shell/manage.sh" gen
```

`gen` 会在当前目录生成 `./run.sh`（若文件已存在则不会覆盖）。生成的文件是独立模板 [run.sh](run.sh) 的副本，可参考[命令示例](examples/commands.sh)。安装终端入口后用 `r gen` 和 `r update`，未安装时用 `bash "$HOME/agent-run-sh/shell/manage.sh" gen` 或将最后的 `gen` 换为 `update`。日常维护只需关注新脚本前部的 **`User-defined Commands`** 区域。

在 `# --- AI insert` 标记下方（新脚本的 `# --- Launcher internals ---` 之前）加入一个命令：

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
check_app		检查 Bash 语法并打印收到的参数。

$ ./run.sh check_app -- -p "two words"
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
修改命令时直接定位 cmd_<name>()，新增命令放在 `# --- AI insert` 标记下方。
默认只写说明注释（`# 说明`），确需更短名称时再加 `# <别名> ->`。
改完执行 `./run.sh --check`。
```

**TSV 输出格式**：
- 每行一个项目命令，无表头。内置 help 不参与列表和计数。
- 按制表符分隔三列：**命令名、别名、说明**（缺失字段留空）。

用 `./run.sh --list --tsv build` 筛选命令名或别名包含 `build` 的行。按字面匹配，区分大小写，无匹配时输出为空。
`./run.sh --check` 会检查 Bash 语法、命令名和别名冲突，以及注册的函数是否存在，不会分派项目命令。

> [!WARNING]
> 执行 `./run.sh --check`、`./run.sh help` 或 `./run.sh --list --tsv` 也会运行脚本的顶层初始化逻辑。遇到陌生仓库时，请先审查 `run.sh` 再执行。

## 调用规则

| 调用 | 行为 |
| --- | --- |
| `./run.sh help` | 列出项目命令、前缀处理器和路径路由。 |
| `./run.sh --help` | 同时显示启动器的用法和选项。 |
| `./run.sh --target=prod check_app` | 执行命令前设置 Bash 变量 `target=prod`。 |
| `./run.sh check_app -- --verbose -p` | 将两个选项原样传给 `cmd_check_app`。 |
| `./run.sh test_unit -- -k smoke` | 示例前缀处理器 `run_test_handler` 收到 `unit -k smoke`。 |
| `./run.sh tests/foo -p plug` | 示例路径路由收到 `tests/foo` 及后续所有参数（原样转发）。 |

**核心规则**：
- **匹配优先级**：已注册的路径路由 → 精确命令名或别名 → 前缀处理器。多个路径或处理器匹配时，最长前缀优先。未知命令返回非零退出码。
- **布尔选项**：建议写成 `--flag=true`（设为 false 用 `--no-flag`）。单写 `--flag` 会消耗后面的非选项参数，可能把命令名当成值。
- **参数分隔符（`--`）**：`--` 之后的参数全部原样转发。`--` 之前的 `-p` 和 `pause` 被启动器保留，用于执行前确认（仅对普通 `cmd_*` 命令生效）。路径路由匹配后，路径之后的所有参数始终原样转发。

> [!NOTE]
> 新项目的路径路由和前缀处理器区域默认为空。表格最后两项需要先添加下方的扩展示例。更新已有项目时会保留已注册的路由和处理器。

## 进阶扩展

按需将下列示例加入对应分段。若已有相同定义，请原地修改，避免重复注册路径。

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

- `r gen` 在当前目录生成 `run.sh`，已有文件不会被覆盖。
- `r update` 用本机安装的模板更新当前项目的框架。
- `r` 查看当前项目帮助，`r <命令>` 执行命令。若项目也有 `gen` 或 `update`，用 `./run.sh gen` 或 `./run.sh update` 调用项目自己的命令。
- 卸载时运行 `"$HOME/agent-run-sh/install.sh" --uninstall`。如果安装时指定了 shell，卸载时也传入相同选项。只移除安装器管理的配置，不删除项目脚本或克隆目录。

在项目根目录试试 `r cap`：
- **匹配规则**：按下划线分段取前缀（`c` + `ap` → `check_app`），仅在常规分派未命中时生效。
- **避免歧义**：唯一候选立即执行；多个候选会列到 `stderr` 并返回失败。增删命令可能改变缩写结果，因此脚本和自动化请始终使用完整命令名或明确别名。
- **进程隔离与兼容**：在独立 Bash 进程中加载 `./run.sh`，不会污染当前交互式 shell。文件头没有 `# run-sh: shortcut-v1` 标记的旧脚本按原方式直接执行。

> [!NOTE]
> 如果已有名为 `r` 的别名或函数，安装脚本会保留它。请先改名再加载 `shell/r.sh`。zsh 用户仍可通过 `builtin r` 重放历史命令。

## 升级旧项目

本仓库原名 **fast_cmd_bash**。新版 `./run.sh` 不再自动执行模糊匹配，升级前请先把 CI 和自动化脚本中的缩写替换为完整命令名或明确别名。

加载终端入口并确认工作区干净后，在项目根目录执行：

```bash
git -C "$HOME/agent-run-sh" pull --ff-only
r update
git diff -- run.sh
./run.sh --check
```

`update` 会重写公共启动器框架和入口，同时保留项目自定义命令与分段。旧项目保留初始化顺序，业务区可能仍位于文件末尾。新模板不预设 `target` 和 `target_dir`。提交前请用 `git diff` 检查差异。早期脚本若缺少可识别的分段标记，请先在其他目录生成新模板，再手动迁移项目命令。
