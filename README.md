# TurnProbe

**Agent 客户端掉线了。哪些工具可能已经执行，结果却没有回来？**

TurnProbe 是纯 MoonBit 的离线 JSONL 审计库和原生 CLI。它按会话重建调用状态，给出待核对 ID、缺失区间和原始行号。它不会重新调用工具，也不会联系模型或服务器。

假设客户端并行发出 `charge` 和 `stock`。第 4 行收到库存结果，第 5 行连接断开。此时重试扣款可能造成重复操作。先看当时的证据，再看从服务端核对后的结果。

## 掉线后有没有重复发起调用？

**0.2.0 候选源码**新增 `review`。公开的 [0.1.1](https://mooncakes.io/docs/hxphieno/turnprobe) 支持 `check` 与 `replay`。以下新命令需在候选源码目录运行。

```sh
./turnprobe review --session cart --at 5 examples/reconciled.jsonl
./turnprobe review --session cart --at 3 examples/retry.jsonl
```

第一份记录中，掉线时的未决调用在第 7 行收到了回执，退出 0。第二份记录的两个调用都收到了成功回执，普通检查会通过。复核在第 5 行发现了新的调用，退出 1，需查询服务端是否产生了两次业务效果。

```text
  L2 charge: pending -> ok@L7
  L5 charge2: absent -> ok@L6
```

[接入 SDK、自动化退出码和迟到冲突处理](docs/REVIEW.md)

## 一分钟复现

安装脚本支持 Apple Silicon macOS 和 Linux x86_64。已有兼容 MoonBit 的环境可跳过 `bootstrap.sh`。工具链和编译产物都放在仓库忽略目录，脚本不会修改 shell 配置。

```sh
# 在当前版本源码的根目录运行
./scripts/bootstrap.sh
./scripts/demo.sh
```

也可以分别运行。首条按设计返回 1，第二条返回 0。

```sh
./turnprobe replay --through 5 examples/reconciled.jsonl
./turnprobe replay examples/reconciled.jsonl
```

```text
SNAPSHOT through L5 (later records excluded)
[cart] failed -> reconcile  applied=5/5
  L1 #1 start  outstanding=0
  L2 #2 call charge  outstanding=1
  L3 #3 call stock  outstanding=2
  L4 #4 ok stock  outstanding=1
  L5 #5 fail  outstanding=1
  calls=2 ok=1 errors=0 failures=1 resumes=0 duplicates=0
  verify externally before retry: charge
REVIEW
```

第 6 行的 `resume` 只恢复会话。第 7 行的 `ok` 才确认原调用 `charge`，第 8 行的 `finish` 关闭会话。全程只有两次调用。详见[样例输入](examples/reconciled.jsonl)和[完整报告](examples/reconciled.expected.json)。

## CLI

```text
turnprobe (check|replay) [--session ID] [--through N] [--json] [--codex] FILE
turnprobe review --session ID --at N [--json] [--codex] FILE
```

```sh
# 交错会话中只检查已结束的 chat
./turnprobe check --session chat examples/disconnect.jsonl

# 检查标准输入，标出重复投递和缺失序号，返回 1
./turnprobe check --json - < examples/damaged.jsonl

# Codex exec 事件子集，第二轮 MCP 调用没有结果，返回 1
./turnprobe replay --codex --session lab:2 examples/codex.jsonl

# 流错误后仍有有效回执。第 4、5 行不能关闭调用，第 6 行才确认结果
./turnprobe replay --codex examples/codex-retry.jsonl
./turnprobe review --codex --session retry:1 --at 4 examples/codex-retry.jsonl

# 错配回执。服务名发生变化，不能关闭同名调用
./turnprobe replay --codex examples/receipt-conflict.jsonl

# 无需重新执行 Agent。对正确样例逐字节比对
./turnprobe replay --json examples/reconciled.jsonl | cmp - examples/reconciled.expected.json
```

| 入口或选项 | 行为 |
| --- | --- |
| `check` / `replay` | 前者给出统计，后者额外列出已采信的状态变化 |
| `review --session ID --at N` | 比较同一份输入的第 N 行与文件末尾，JSON 协议为 `turnprobe/review-v1` |
| `--session` | 精确匹配一个会话。以 `--` 开头的 ID 用 `--session=ID`。结构损坏仍影响所有会话，找不到会话返回 1 |
| `--through N` | 只评估前 N 个物理行，含空行。N 取 1 至 100000，超过文件长度则取到 EOF。快照不会宣称验证后续记录 |
| `--json` | check 和 replay 的标准输出只有一份 `turnprobe/v1` 报告。`through` 和事件 `id` 只在有值时出现 |
| `--codex` | 解析单个 Codex exec 线程，按轮次生成 `thread_id:序号`。覆盖命令和 MCP 调用，保留轮内错误与告警的行号，详见[流错误语义](docs/PROTOCOL.md#codex-流错误) |
| `FILE` | 路径或 `-`。以连字符开头的文件可使用 `./文件名` |

**check 与 replay 退出码**　0 表示所选范围的生命周期完整且无诊断，1 表示需要复核，2 表示用法、读取、写入、UTF-8 或总字节上限错误。`--json` 模式的致命诊断写到标准错误，遇到输出中断时应丢弃残缺的标准输出。已记录的工具失败 `error` 可以正常闭环。需要工具全部成功时，还应检查各会话的 `errors == 0`。重复投递即使去重后可以结束，仍返回 1。

## 接入自己的客户端

由生产者持久化每个会话单调递增的 `seq`，重送同一事件时沿用原序号。只导出下面的白名单字段，调用 ID 应为脱敏后的稳定别名。序号由采集端事后补齐会掩盖丢包。

```jsonl
{"session":"demo","seq":1,"type":"start"}
{"session":"demo","seq":2,"type":"call","id":"c1"}
{"session":"demo","seq":3,"type":"ok","id":"c1"}
{"session":"demo","seq":4,"type":"finish"}
```

应用内可直接调用根包，公开接口见 [pkg.generated.mbti](pkg.generated.mbti)，编译示例见 [replay_test.mbt](replay_test.mbt)。使用已发布的 0.1.1 版时，在消费项目根目录执行 `moon add hxphieno/turnprobe@0.1.1`，再将下面的导入加到调用方的 `moon.pkg`。可在 [MoonCakes](https://mooncakes.io/docs/hxphieno/turnprobe) 查询模块信息。

```text
import {
  "hxphieno/turnprobe" @turnprobe,
}
```

```moonbit
let snapshot = @turnprobe.audit(input, session="demo", through=2, replay=true)
let unresolved = snapshot.sessions[0].pending // 在此示例中为 ["c1"]
```

## 验证与边界

```sh
./scripts/test.sh
./scripts/scale.sh
./scripts/bench.sh
# 在 Git 检出目录内核对离线源码包，不触发发布
./scripts/package.sh
```

本地打包后可在 `_build/publish/` 找到源码 ZIP。脚本逐个检查包内文件是否和 Git 跟踪的非隐藏项目文件一致，核验执行权限，再用独立模块从 ZIP 导入并测试公开接口。打包和验包均不会发布到 MoonCakes。

原生程序只依赖 MoonBit 标准库。验证脚本另需 Python 3.9+，无需 pip。`./turnprobe` 增量构建后调用 `_build/native/release/build/cmd/turnprobe/turnprobe.exe`。这是当前平台的原生可执行文件，单独运行不需要 Python。固定工具链为 `moonc v1.0.0-rc3+59b6157b9`、`moon 0.1.20261218`。其他系统可用[官方工具链](https://www.moonbitlang.com/download/)和原生 C 编译器尝试 `moon build --target native --release`。候选版在 macOS arm64 本机实测。已发布的 0.1.1 通过了 [Ubuntu 与 macOS CI](https://github.com/hxphieno/TurnProbe/actions/runs/52558183833)，候选版尚未远程验证。

输入按批读取，CLI 最多 16 MiB。库最多扫描 100000 行，单行最多 1048576 个 UTF-16 码元。允许开头的一个 BOM、CRLF、空行以及无结尾换行。快照仍会读取并解码完整输入。报告保留会话和调用 ID，不能当成自动匿名化工具。所有示例均为合成记录。

- [协议、状态机与恢复手册](docs/PROTOCOL.md)
- [核验方法、设计理由和来源](docs/VERIFICATION.md)
- [延迟、p95 与峰值内存](docs/BENCHMARKS.md)
- [七组可复用合成样例](examples/README.md)
- [项目基线与贡献说明](CHANGELOG.md)

## 开发与许可

采用 [MIT](LICENSE) 许可证。Codex 参与需求分析与方案设计，完成主要代码、测试、脚本及文档编写。另有独立 AI 审查和进程级参考模型验证，详见[核验记录](docs/VERIFICATION.md)。首次公开的 15 次提交沿用本地项目署名 TurnProbe contributors。
