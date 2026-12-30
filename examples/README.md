# 合成样例与复核方法

以下记录和预期报告是本项目自行构造的测试数据，随项目按 MIT 许可提供。所有标识符、工具名、服务名和输出均为虚构。没有从用户历史、公司系统或公开会话抓取日志。`codex.jsonl` 和 `receipt-conflict.jsonl` 的字段参考 [OpenAI Codex 事件定义](https://github.com/openai/codex/blob/main/sdk/typescript/src/events.ts)和[条目定义](https://github.com/openai/codex/blob/main/sdk/typescript/src/items.ts)，参照范围仅为字段语义，项目采用 [Apache-2.0](https://github.com/openai/codex/blob/main/LICENSE)。

| 文件 | 看什么 | 完整日志退出码 |
| --- | --- | ---: |
| disconnect.jsonl | 并行请求中 charge 未收到结果，另一个会话 chat 独立完成 | 1 |
| reconciled.jsonl | 第 5 行掉线，第 7 行才获得原 ID 的结果 | 0 |
| retry.jsonl | 掉线后新调用与原回执先后到达。review --session cart --at 3 返回 1 | 0 |
| damaged.jsonl | 重复的第 2 号事件无法替代缺失的第 3 号 | 1 |
| codex.jsonl | 第一轮已闭合，第二轮 MCP 未收到结果 | 1 |
| codex-retry.jsonl | 流错误和告警出现后，原命令仍在第 6 行收到了回执 | 0 |
| receipt-conflict.jsonl | 同名 ID 的回执来自另一服务器，不能据此确认操作成功 | 1 |

在仓库根目录运行 `./scripts/demo.sh`。retry.jsonl 的两个不同判定由 tests/review.py 直接断言。其余每个 `*.expected.json` 是对应 `replay --json` 全量输出的逐字节基准，末三项需加 `--codex`。codex-retry.jsonl 的步骤、错误分支与脱敏要求见 `tests/codex_retry.py`。`tests/cli.py` 分别从路径和标准输入运行并比对，避免只验证其中一个入口。

独立消费者样例 [consumer_test.mbt](consumer_test.mbt) 使用三个公开 API 核对迟到回执、会话筛选为空和首轮前告警。运行 `./scripts/demo.sh --sdk` 会在临时消费模块的 `moon.pkg` 中配置 `"hxphieno/turnprobe" @turnprobe` 测试导入，并直接编译包内的这份示例。该样例需要候选源码中的 review，已发布的 0.1.1 不包含这个接口。

如要复现自己的问题，请构造最小合成轨迹。保持序号、相等关系和边界，替换全部 ID，不复制命令、工具参数、用户消息或服务端结果正文。
