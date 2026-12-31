# 工程核验与技术选择

## 从干净源码复现

1. 用 `git archive HEAD` 导出源码，或在全新检出目录运行。不要复制旧的 `_build`。Apple Silicon macOS 需有可用的系统 C 工具链、curl、shasum、tar 和 Python 3.9+。
2. 运行 `./scripts/bootstrap.sh`。脚本按固定版本从 MoonBit 官方下载，先比对 SHA-256 再解包，在 `.tools/moon` 内构建 native 标准库。macOS 和 core 校验值来自实测的官方归档，Linux x86_64 校验值取自官方同版本的 `.sha256` 文件，用于检测内容变化。已有同名工具链目录时脚本不会覆盖。离线复现可事先放入相同的 `.tools/compiler.tar.gz` 和 `.tools/core.tar.gz`。
3. 运行 `./scripts/test.sh`，核对格式、无警告类型检查、MoonBit 测试、release 构建、进程外测试、README 入口和演示。另运行 `./scripts/scale.sh` 验证规模边界。
4. 当公开接口变动时，检查 `git diff -- '*.mbti'`。示例的 `*.expected.json` 是随仓库审阅的基准，不在测试时自动改写。报告包含真实物理行号，改动样例空行也会导致差异。

## 2026-12-31 · Studio 本地验证

基于 `9793b84` 的原生可执行文件和新编译的 JS 后端进行 73 组进程对照，逐字段比较 JSON 结构和相应 CLI 退出码。包含原有七份样例、检查点、Codex 首轮前告警、冲突撤回、重复键、数字边界、BOM 和换行差异。对调用跨度、峰值、重叠与顺序调用另做断言。打包 ZIP 后，从解压副本编译三个既有 MoonBit 消费者测试。

Apple Silicon macOS 上用独立 Chrome 打开本地 HTML。早期使用模块 Worker 的版本被本地文件跨域策略拦截，改为在单一经典 Worker 中内嵌编译后的 CommonJS，未关闭浏览器安全机制。四个窗口宽度为 390、950、1280、1440 像素。实际操作覆盖导入、粘贴、时间线、诊断、未决筛选、越界、清空和许可证。测试期间页面未观察到 HTTP(S) 请求或脚本错误。尚未验证 Safari、Firefox、移动设备或辅助技术的完整体验。

万行合成输入包含 4999 个闭合调用。一次本机 Node 测量为 75 毫秒，含 MoonBit 报告计算、跨语言序列化及 JSON 解析。独立浏览器从文件选择操作到出现对照的单次观测为 243 毫秒，含自动化等待。没有将单次值作为 p95 或性能保证。命令见[运行说明](STUDIO.md#实现与验证)。

## 2026-12-31 · 首轮前告警与消费者

本机为 Apple Silicon macOS，沿用固定的 MoonBit 工具链。用[合成输入](PROTOCOL.md#首轮之前的告警)对照 `340e866` 和 `ab7ae7d`。旧版在第 2 行报告 outside_turn 且没有会话。新版仍退出 1，在第 2 行记录 pre_turn_warning，回放第 3 至 6 行，采信第 5 行的成功回执。截断、错误级别、跨线程、额外字段及轮后超时形态的断言见 [codex_retry.py](../tests/codex_retry.py)。未采集用户日志或在线调用模型。

`./scripts/test.sh` 核对 22 项 MoonBit 测试、84 次 CLI 调用、2401 条状态序列、240 个交错前缀、44 项对抗检查、113 组双回放对照及 49 次 Codex 进程检查。使用 `moon info --frozen` 重新生成接口文件，交给 CI 比对差异。另在 Git 检出目录运行 `./scripts/demo.sh --sdk` 核对 11 个命令的退出码、CLI 基准输出与 3 个独立消费测试。此处仅记录本机证据，未复测新候选的远程系统或冷启动下载。

## 2026-12-30 候选版复核

在独立工作树保留 `68b059a` 的 release 二进制，按[同机对照](BENCHMARKS.md)复测。19 项 MoonBit 测试、原 84 次 CLI 调用、44 项对抗检查、2401 条状态序列、240 个交错前缀通过。新测试另有 113 组跨时点对比。每组由两个独立的旧版 replay 进程生成前缀和全量证据，Python 再独立按 ID 关联，比对新命令的两份摘要、调用行、回执行、判定以及退出码。默认 CI 在同一版上做双回放对照，复测旧版需要显式传入基线二进制。

十万行测试额外检验仅最后一笔待确认的情况。独立模块从本地 ZIP 同时调用 audit 和 review。对抗测试暴露了损坏行会掩盖检查点越界的问题，已用两种输入格式补充回归。该验证不等同于第三方人工审计或候选版远程 CI。

## 2026-12-29 本机记录

Apple Silicon macOS，MoonBit 编译器 `v1.0.0-rc3+59b6157b9`，CLI `0.1.20261218`。所有测试使用合成数据。以下为首次公开前的本机记录。公开后的各平台结果见 [GitHub Actions](https://github.com/hxphieno/TurnProbe/actions/workflows/ci.yml)。

| 检查 | 本机结果 | 证据 |
| --- | --- | --- |
| MoonBit 单元与包外测试 | 15 项通过 | `event_wbtest.mbt`、`replay_test.mbt`、`codex_test.mbt`、`snapshot_test.mbt` |
| 进程级对照 | 84 次调用通过 | `tests/cli.py` 独立启动原生二进制，检查 stdout、stderr 与退出码 |
| 对抗性输入 | 44 次进程检查 | `tests/adversarial.py` 覆盖截断、嵌套、非法 UTF-8、控制字符、错误管道、同名跨会话 ID、错配的线程与轮次 |
| 独立状态机对照 | 2401 个序列全部一致 | `tests/state_oracle.py` 独立设计的有限参考模型，固定 start 后穷举 7⁴ 个单 ID 事件后缀。单独一次进程调用，核对采信数量、阶段和未决集合 |
| 并发和恢复 | 240 个交错前缀 | 两个调用的 6 种合法顺序 × 5 个故障位置 × 8 个截断点，以集合差独立推导 pending |
| 逐条故障注入 | 24 个变体，包含在上述 84 次内 | 对 8 行已恢复日志分别删除、重复、篡改相同序号，验证回退位置 |
| 时间截面 | 8 个截断点 | `--through N` 与只输入前 N 行的报告一致，另外检查未来冲突 |
| 规模复核 | 100000 行，6066648 字节，49999 次调用全部闭合 | `tests/scale.py` 生成数据并核对统计。0.1.1 本机 release 一次测量 0.102 秒，含进程启动和管道，不含合成和编译，仅供该输入参考 |

外部对照曾发现 BOM 导致首行损坏及默认字符串排序与字典序不同，修复和回归见 `6f0e0ff`。另一次独立 AI 审查在 Codex 投影中复现了同一 ID 改型、跨服务器错配和矛盾回执被记作成功的情况，并发现带双连字符的会话无法选择。现有代码保存同轮 ID 类型、只在活跃调用期间比较身份字段、拒绝矛盾结果，并支持 `--session=ID`。测试程序独立于 MoonBit 实现，未经过第三方人工审计。

第二轮独立审查复现了输出管道关闭却返回 0、前置终态证据被覆盖和显式线程混淆。`f311415` 改用可检查结果的异步写入，`b639a47` 在接收结果前校验上下文和事件阶段。测试脚本使用 `python3 -E`，避免外部 `PYTHONOPTIMIZE` 跳过断言。`parse_row` 仅在该函数中使用固定版本可见的 ParseError 变体，局部关闭该类型的未来可见性提示。升级编译器时须核对这些变体及相关诊断，禁止直接打印可能带有原文的解析错误。

## 离线打包

在 Git 检出目录运行 `./scripts/package.sh`。它使用 `moon package --frozen --list` 生成本地 ZIP，检查文件清单、文件内容与可执行位，并在临时 `moon.work` 内仅引用解压副本。解压后的 [consumer_test.mbt](../examples/consumer_test.mbt) 原样复制到消费端，用 `moon test --frozen` 核对第 2 行的未决 ID、原始行号、完整日志的最终判定、缺失会话以及首轮前告警。测试结束自动清理临时目录。这里没有注册表登录、上传或远程发布验证。

## 为什么选这个边界

[RunLedger](https://mooncakes.io/docs/nawei123/runledger) 关注评测请求和 token 用量对账。[moonbitlang/workflow](https://mooncakes.io/docs/moonbitlang/workflow) 提供工作流执行与日志重放能力。[MoonFlowGraph](https://github.com/AlexenderSokolov/moonflowgraph) 面向任务图和来源追踪。TurnProbe 针对客户端故障调查，核心结果是某一时刻仍不确定的调用集合及可追溯的证据。公开检索并不能证明全生态没有相似项目。

- **MoonBit 原生实现。** 解析、两遍重建、Codex 适配、报告和命令行均用 MoonBit。标准库的 JSON 原始数字表示避免先转为 Double 造成的序号误判。使用异步标准库读取普通文件和管道，并在解码前限制字节数。
- **分离信封与投影。** 标准格式依赖生产者序号。Codex 模式没有可用的传输序号，只能验证生命周期。把两个模式直接混合会产生虚假的缺口保证。
- **两遍和内存上限。** 单遍输出一旦宣布扣款已确认，后面同序号的冲突会使结论失效。索引后回放可以精确回退。当前面向有界的离线事故片段，不适合无限流。
- **封闭字段。** 标准信封只接受最少必要证据，便于判定同序号事件是否相等。外部格式只保留投影字段。输出仍含标识符，应在采集前替换敏感 ID。
- **状态与业务结果分开。** 可验证的失败回执也能闭合调用。传输中断不能闭合调用。脚本只检测日志一致性，业务重试须由应用策略决定。

## 来源与 AI 使用

本项目原创实现。未移植第三方代码，未打包外部日志、模型权重或 SDK。依赖 [MoonBit core](https://github.com/moonbitlang/core) 的标准库，许可见其 [Apache-2.0 许可证](https://github.com/moonbitlang/core/blob/main/LICENSE)。Codex 适配参考 [OpenAI Codex（Apache-2.0）](https://github.com/openai/codex/blob/main/LICENSE) 的 [OpenAI 公开事件定义](https://github.com/openai/codex/blob/main/sdk/typescript/src/events.ts)和[工具条目定义](https://github.com/openai/codex/blob/main/sdk/typescript/src/items.ts)。上游主分支会变化，本项目兼容范围以协议文档和夹具为准。

本仓库与源码 ZIP 的原创代码和合成样例使用 [MIT](../LICENSE)。源码 ZIP 不含工具链、MoonBit core 或预编译二进制。固定版本的 core 包含 Apache-2.0 的 LICENSE 和列明第三方来源的 NOTICE，两份文件在安装后可从 `.tools/moon/lib/core/` 查阅。若另行分发编译产物，需要重新核对实际链接的软件、各自许可和需附带的声明。Codex 公开格式只作兼容性参考，固定引用与合成复现见[协议](PROTOCOL.md#首轮之前的告警)。

AI 编程助手参与了需求分析、文档检索、接口设计、主要代码与测试生成、故障定位、脚本和说明编写。参赛者需亲自核对实现、许可、外部行为和测试，在认可技术选择后再提交。建议现场解释为什么相同序号的冲突要回退、为什么 fail 不清空 pending，以及为什么没有生产者序号就无法证明没有丢包。
