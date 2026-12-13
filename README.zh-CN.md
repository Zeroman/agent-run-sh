# agent-run-sh

[English](README.md) · [终端缩写](#终端缩写) · [升级旧项目](#升级旧项目)

让编码 Agent、CI 和团队成员从同一个入口查找和执行项目命令。每个项目只需提交一个可执行的 `run.sh`。写一个 Bash 函数就能新增命令，旁边的注释会自动出现在帮助里。

```bash
./run.sh --list --tsv      # 不用读完整个脚本就能发现命令
./run.sh check_app         # 按完整名称执行
./run.sh check_app -- -p   # 将 -p 传给命令
```

直接调用不会根据缩写猜测要执行的命令。喜欢缩写的用户可以在终端加载 `r`，用 `r cap` 调用 `check_app`。

## 快速开始

需要 PATH 中的 Bash 4+、awk 和常用 Unix 工具。macOS 用户请先用 `bash --version` 检查版本。在你信任的项目根目录执行以下命令。

```bash
git clone https://github.com/Zeroman/agent-run-sh.git "$HOME/agent-run-sh"
"$HOME/agent-run-sh/run.sh" gen
```

`gen` 在当前目录生成 `run.sh`，已有文件会保留。打开生成的文件，在末尾 **AI insert** 标记下方、**Script Entrypoint** 之前加入以下函数。

```bash
cmd_check_app() { # ca -> 检查 Bash 语法并打印收到的参数。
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

`./run.sh ca` 也能执行这个函数。不需要别名时删掉 `ca ->` 即可。命令名和别名不能重复。把生成的脚本提交到项目后，其他人无需克隆本仓库即可运行。

## 给编码 Agent 的指引

可以把下面这段放进项目的 `AGENTS.md`。

```text
在项目根目录执行命令。先用 ./run.sh --list --tsv 查找命令，
用 ./run.sh help 查看路径路由和前缀处理器。使用完整命令名，
传给底层工具的选项放在 -- 后面。
修改命令时直接定位 cmd_<name>()，新增命令放在文件末尾的 AI insert 标记下方。
改完执行 bash -n run.sh 和 ./run.sh help。
```

TSV 每行一个普通命令，无表头。三列依次为**命令名、别名、说明**，缺失字段留空。解析时按制表符分隔。查询帮助和命令列表也会执行脚本顶层初始化，遇到陌生项目请先检查脚本。

## 调用规则

| 调用 | 行为 |
| --- | --- |
| `./run.sh help` | 列出命令、前缀处理器和路径路由。 |
| `./run.sh --target=prod check_app` | 执行命令前设置 Bash 变量 `target`。 |
| `./run.sh check_app -- --verbose -p` | 原样传入两个选项。 |
| `./run.sh test_unit -- -k smoke` | 示例处理器 `run_test_handler` 收到 `unit -k smoke`。 |
| `./run.sh tests/foo -p plug` | 示例路径路由收到路径和后续所有参数。 |

匹配顺序为已注册的路径、精确命令名或别名、前缀处理器。多个路径或处理器匹配时优先选择最长前缀。未知命令返回非零退出码。模板带有示例路由和处理器，使用前请检查，尤其是会调用 Docker 的 `dc_`。

布尔值建议写成 `--flag=true`。单写 `--flag` 可能把后面的命令名当成值。分隔符 `--` 之前的 `-p` 和 `pause` 会被启动器移除，仅普通命令会要求执行前确认。路径路由匹配后，路径之后的参数全部原样转发。

## 终端缩写

将下面一行加入 `~/.bashrc` 或 `~/.zshrc`，也可以直接在当前终端执行。

```bash
source "$HOME/agent-run-sh/shell/r.sh"
```

在项目根目录试试 `r cap`。匹配器按下划线分段取前缀，`c` 和 `ap` 可以匹配 `check_app`。常规分派未命中时才尝试缩写。唯一候选会立即执行，多个候选会列到标准错误并返回失败。增删命令可能改变缩写结果。

包装函数在独立 Bash 进程中加载项目脚本。文件头没有 `shortcut-v1` 标记的旧脚本按原方式执行。zsh 中的 `r` 会覆盖内置的历史重放命令，仍可用 `builtin r` 调用。想保留原来的 `r`，可以加载后执行 `unfunction r`，改用 `run_shortcut`。

## 升级旧项目

本仓库原名 **fast_cmd_bash**。新版 `./run.sh` 不再自动执行模糊匹配。升级前请把 CI 和自动化脚本中的缩写替换为完整命令或明确别名。

如果旧脚本含有兼容的分段标记，先确认工作区干净，再从项目根目录执行以下命令。

```bash
git -C "$HOME/agent-run-sh" pull --ff-only
"$HOME/agent-run-sh/run.sh" update
git diff -- run.sh
bash -n run.sh && ./run.sh help
```

更新会改写公共框架和入口，提交前请检查差异。早期脚本如果缺少可识别的分段标记，请在其他目录生成新模板，再手动迁移项目命令。
