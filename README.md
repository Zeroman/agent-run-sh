# run.sh

项目只需一个可执行的 `run.sh` 和 Bash 4+。在项目目录中运行本仓库的
`/path/to/run_sh/run.sh gen` 生成脚本。将下列函数放在 AI insert 标记后、入口前。

```bash
cmd_build_app() { # ba -> Build app
    pnpm build "$@"
}
```

## 项目和自动化

```bash
./run.sh help
./run.sh --list --tsv
./run.sh build_app
./run.sh ba
```

TSV 只列普通命令，每行依次为命令名、别名、说明，无表头，缺失字段留空。
路径路由与前缀处理器见 help。直接调用保留精确名称、别名、路径路由和
前缀处理器。未命中的命令返回非零退出码。Agent 和 CI 应使用完整命令名。

路径路由会原样转发路径后的全部参数，例如 `./run.sh tests/foo -p plug`。
普通命令和前缀处理器使用 `--` 结束参数解析，例如 `./run.sh test_x -- -p plug`。
在分隔符之前，启动器会移除 `-p` 和 `pause`，仅普通命令会要求执行前确认。
布尔参数建议写成 `--flag=true`，因为 `--flag hello` 会把 hello 当成值。

## 终端快捷调用

在 ~/.zshrc 或 ~/.bashrc 中加载一次，路径换成本仓库的实际位置。

```bash
source /path/to/run_sh/shell/r.sh
```

进入包含新版 run.sh 的项目，运行 `r bap` 即可匹配 `build_app`。
优先使用项目原有的路径、精确命令、别名和处理器。只有唯一的模糊候选会
自动执行。多个候选会列出并返回失败，终端中会高亮匹配部分。缩写按下划线分段匹配各段前缀，
允许跳过中间的段。新增或删除命令可能改变缩写结果。

`r` 与 `run_shortcut` 等价。zsh 内置的历史重放命令可用 `builtin r` 调用。
如需保留原来的 r，在加载后执行 `unfunction r` 并使用 `run_shortcut`。

快捷入口在独立 Bash 进程中加载公共匹配器和项目脚本，复用同一份命令索引。
仅在可信项目中运行。没有 shortcut-v1 标记的旧脚本直接按原方式执行，
其模糊行为取决于旧版本。项目脚本无需安装公共匹配器即可直接使用。

## 升级已有项目

升级前检查 CI、文档和其他脚本中的缩写调用，替换为完整命令或明确别名。
在目标项目目录运行 `/path/to/run_sh/run.sh update` 会改写项目的公共框架。
检查版本控制差异，并运行 `bash -n run.sh` 和 `./run.sh help`。
升级后 `./run.sh` 不再自动执行模糊匹配，交互缩写请用 `r`。
