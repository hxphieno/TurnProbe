# 事件协议与排障手册

## 输入契约

一行一个 JSON 对象。拒绝重复键和未声明字段，禁止把命令、凭证、工具参数或返回正文塞进标准信封。`session` 与 `id` 匹配 `[A-Za-z0-9._:-]{1,128}`。`seq` 为 1 至 1000000000 的十进制整数，不接受字符串、小数或科学计数。每会话从 1 起，跨会话可任意交错，物理行号从 1 开始。

| type | 所处阶段 | 是否带 id | 变更 |
| --- | --- | --- | --- |
| start | new | 否 | 进入 active |
| call | active | 是 | 将从未使用过的 ID 放入 pending |
| ok 或 error | active | 是 | 从 pending 移除对应 ID，累计明确成功或失败 |
| fail | active | 否 | 进入 failed，所有未决 ID 继续保留 |
| resume | failed | 否 | 回到 active，未决集合保持不变 |
| finish | active | 否 | 仅在 pending 为空时进入 finished |

`failed` 阶段只允许 `resume`。已结束的会话不能再接收新序号。并发调用可以任意次序返回。允许恢复后发起其他 ID 的独立操作。工具调用结果为 `error` 不表示其他调用失败。审计器无法证明两个不同 ID 是否指向同一业务意图。

## 收到 REVIEW 后

| action | 操作 |
| --- | --- |
| repair_log | 按行号检查源日志和采集端。先处理损坏、缺失、冲突、乱序或协议错误，再用保留原始证据的副本重审 |
| reconcile | 按 pending 中的 ID 查服务端回执或幂等记录。未知结果不得直接当作失败重试 |
| await_resume | 已记录会话故障且无未决调用。等待明确恢复事件 |
| await_events | 会话未结束。核对采集是否完毕 |
| done | 已采信前缀正常终止。仍须检查 clean 及重复投递告警 |

例如掉线后仍未核对的扣款，不应靠手工补写一个成功事件来消除告警。真实接入应保留原始记录，只有生产者得到可信回执后才导出相应结果。工具无法验证回执真伪、保证外部副作用恰好一次或恢复已丢失的数据。

## 为什么需要两遍

1. 以会话和序号索引首次出现的事件。相同类型、相同 ID 为 `duplicate`，指向首次出现行，重复项不再累计。内容不同为 `conflict`，**从首次出现处撤回**，不能保留已变得可疑的成功结果。
2. 新序号跳过预期值时记录 `jump`，首次见到较小的序号记为 `late`。当唯一序号数等于最大序号时可直接判定无缺口，否则升序遍历唯一序号得到闭区间 `gaps`。例如 1、3、2 没有最终缺号，但到达顺序错误，回放止于 1。1、1000000000 只生成一个缺口区间。
3. 按原始顺序应用无歧义前缀。在首个阻断点或非法转换前停止。未知归属的坏行形成全局屏障，标准格式继续收集后面的序号证据，Codex 投影遇到无法解释的边界立即停止。后续步骤和未采信后缀均不计入调用统计。
4. 只输出选中会话。会话名和 pending 按 ASCII 字典序排列，步骤按物理行序排列。索引和结果占 O(n) 空间，排序令整体时间上界在常规哈希表假设下为 O(n log n)。

`observed` 是所选范围内可解码的信封数，包含重复和被阻断的后缀。`applied` 是已采信的唯一事件数。恒有 `calls = succeeded + errors + len(pending)`。没有终态时无法从日志推断尾部具体丢了几条。`--through` 的结论仅适用于该物理行前缀，后面的冲突可能推翻早期快照。

## Codex exec 子集

按 [events.ts](https://github.com/openai/codex/blob/main/sdk/typescript/src/events.ts) 和 [items.ts](https://github.com/openai/codex/blob/main/sdk/typescript/src/items.ts) 的公开字段手写映射，不依赖 SDK。仅校验投影所需字段，忽略工具正文和用量。使用合成数据对齐字段，尚未使用真实用户日志验证。

- 每个文件一个 `thread.started`，其后可以连续出现多个不重叠的 turn。`turn.started`、`turn.completed`、`turn.failed` 分别投影为 start、finish、fail。新轮次独立计数，不自动解除上轮的未决状态。
- `command_execution` 与 `mcp_tool_call` 的 `item.started` 要求 `in_progress`，`item.completed` 的 `completed` 或 `failed` 对应 ok 或 error。命令附带非空 exit_code 时检查其整数格式及与 status 的一致性。MCP 的 completed 不能同时携带非空 error。矛盾结果标为 `contradictory_result`，不关闭待核对 ID。缺少可选状态佐证时只检查 status。在同一轮内，已结束的 ID 也不得改型。调用期间若前后提供的 command、server 或 tool 不一致，报告 `item_identity_changed` 并保留待核对 ID。只在内存比较这些字段，不在报告中输出，不比较业务参数。`item.updated` 只接受已跟踪且仍在进行的调用，不计为新调用。
- `agent_message`、`reasoning` 与 `todo_list` 不产生事件。遇到未知类型、文件变更、其他工具或异常边界，保守给出诊断。支持范围以测试为准。
- `seq` 由投影顺序生成，不能检测原始传输的任意缺号，或同时遗漏的一整对开始和结束。可发现孤立结果、重复使用 ID、缺少回执、异常终止。使用 `line` 返回原始输入定位。

- 如果额外提供外层 `thread_id`，必须与线程开始一致。每轮首次提供的外层 `turn_id` 绑定该轮，同一轮不允许变化，不同轮不能复用。两种扩展 ID 均需符合标识符规范。未给出的上下文无法核验。
- 命令的开始或更新若已经携带非空 `exit_code`，或进行中的 MCP 调用带有非空 `error`，将阻断投影并报 `premature_result`，不允许后续结果掩盖矛盾。仍不验证业务内容。

## 常见诊断

`issues` 是影响所有选中会话的全局诊断，`findings` 是会话内问题。`line=0` 用于没有对应行的情况，`seq=0` 或 `related_line=0` 表示不适用。

- `incomplete_json` 常见于半行截断，`duplicate_key` 表示解码后出现重复字段，`nesting_limit` 限制容器深度为 128，忽略带转义的字符串内的括号。`bad_json_object`、`bad_envelope`、`line_limit`、`row_too_long` 分别检查 JSON 对象及重复键、协议字段、行数、单行长度。
- `missing_start`、`second_start`、`resume_required`、`unexpected_resume`、`after_finish` 提示会话边界错误。
- `orphan_result`、`second_result`、`reused_id`、`unresolved_calls` 提示调用配对错误。
- `empty_input`、`no_turn`、`session_not_found` 防止空输入或错误筛选被当作成功。
- 致命错误退出 2。JSON 模式下标准错误使用 turnprobe/error-v1，包含 code 与 hint。usage、open_failed、read_failed、invalid_utf8、input_too_large、write_failed 分别对应参数、路径、读取、解码、总大小、输出失败。输出或标准错误本身不可写时不保证能收到完整诊断，应始终检查退出码。

## Codex 流错误

一个运行中的 turn 可能先输出顶层 `error`，随后收到重试结果，也可能最终以 `turn.failed` 结束。用 `replay --codex` 看通知和回执的原始行号。错误消息、命令正文和告警内容均不进入报告。以下行为仅限已开始且未结束的当前轮次。

| 输入 | replay 步骤 | 对调用的影响 |
| --- | --- | --- |
| 顶层 `error`，message 为字符串 | `thread_error` | 不推断重试，不改变未决集合 |
| `item.completed`，item.type 为 `error`，message 为字符串 | severity 为 warning 时记 `item_warning`，省略时记 `item_error` | 记录通知，不当作工具失败 |
| 命令或 MCP 的有效失败回执 | `error` | 关闭匹配的调用，计入 errors |
| `turn.failed` | `fail` | 会话转为 failed，保留全部未决调用，计入 failures |

上述三种通知步骤（thread_error、item_warning、item_error）各占一个投影序号，计入 observed 与 applied。接入方匹配 step.kind 时要处理这些新增值。它们没有工具 ID，不影响 calls、errors 和 failures。只要最终有有效回执且生命周期闭合，复核可以通过。如果业务要求流中完全没有告警，请另查 replay 的步骤列表。只读 check 的 clean 不能证明全程无错误消息。

通知后立即断流时会话仍未结束。若缺回执却收到 `turn.completed`，仍报 `unresolved_calls`。未通过线程或轮次检查、通知 ID 与工具 ID 改型、未知 severity、非字符串 message 仍阻断解析。轮次之外仅允许下述首轮前告警继续投影。标准信封不能注入这些步骤。

核对依据为 OpenAI Codex 的[事件定义](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/sdk/typescript/src/events.ts#L65-L75)、[错误条目](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/sdk/typescript/src/items.ts#L205-L211)和[JSONL 输出实现](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/codex-rs/exec/src/event_processor_with_jsonl_output.rs#L612-L656)。样例为独立构造的合成数据，未使用真实会话。

### 首轮之前的告警

在 `thread.started` 和第一次 `turn.started` 之间，以下合成记录会产生全局诊断 `pre_turn_warning`。仅接受所示字段，顶层还可附带匹配当前线程的 `thread_id`。必须有合法的条目 ID、字符串消息和明确的 warning 级别。带有轮次标识、额外字段、顶层 error 或缺少级别时停止投影。轮次结束后出现同形通知也停止，报 `outside_turn`。

```json
{"type":"item.completed","item":{"type":"error","id":"item_0","message":"synthetic","severity":"warning"}}
```

报告只记录诊断码与行号。该行不生成会话、步骤、序号或回执。即使后续轮次闭合，仍有 `clean=false`、`clear=false`，CLI 退出 1。若直到输入末尾都没有轮次，另报 `no_turn`，指定的会话不存在则另报 `session_not_found`。请回到受控环境核对告警原文，event stream lag 可能意味着丢失了事件。不要根据消息关键词推断可重试。

用仓库中已有的合成记录构造这种顺序。输出应含第 2 行诊断、第 4 行调用和第 5 行成功回执。

```sh
{ sed -n '1p;5p' examples/codex-retry.jsonl; sed -n '2,3p;6,7p' examples/codex-retry.jsonl; } | ./turnprobe replay --codex -
```

核对的是上游普通 exec JSON 模式允许的顺序。初始化可能[投递启动告警](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/codex-rs/app-server/src/message_processor.rs#L807-L818)。客户端[输出线程开始](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/codex-rs/exec/src/event_processor_with_jsonl_output.rs#L860-L873)后[提交首轮](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/codex-rs/exec/src/lib.rs#L1528-L1547)，再[消费队列](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/codex-rs/exec/src/lib.rs#L1699-L1710)。[通知筛选](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/codex-rs/exec/src/lib.rs#L2244-L2256)接受全局配置告警。[转换器](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/codex-rs/exec/src/event_processor_with_jsonl_output.rs#L612-L644)和[上游单元测试](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/codex-rs/exec/src/event_processor_with_jsonl_output_tests.rs#L73-L98)表明告警可在无活跃轮次时产生完成条目并保持 Running。相同外形也可能来自[队列丢事件](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/codex-rs/exec/src/lib.rs#L1851-L1855)或[等待后续轮次超时](https://github.com/openai/codex/blob/cfbdbdcc4a6308425c91e70d30fca332f1bdd530/codex-rs/exec/src/lib.rs#L1694-L1697)。这些依据不保证每次启动都会有告警。
