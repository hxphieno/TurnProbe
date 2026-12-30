# 掉线后，怎样核对迟到回执

从同一份不可变 JSONL 里选择一个会话和一条物理行。把它当作掉线时最后看到的行，随后用完整日志重新检查。两次判断分别成立，不能用最终状态覆盖先前认知。工具不向任何外部系统发起请求，也不能判断不同调用是否有相同业务意图。

## 可直接运行的三次检查

下面命令在 0.2.0 候选源码根目录执行。只用合成数据，任何操作都不会真的扣款。

```sh
./turnprobe review --session cart --at 5 examples/reconciled.jsonl
./turnprobe review --session cart --at 3 examples/retry.jsonl
./turnprobe review --codex --session checkout:1 --at 3 --json - < examples/receipt-conflict.jsonl
```

1. 退出 0。第 5 行掉线时，唯一未决调用是第 2 行的 `charge`。第 6 行恢复会话并不能证明成功，第 7 行才有原 ID 的成功回执。已收妥的库存调用不会挤入变化列表。
2. 退出 1。第 3 行后，程序又发起了 `charge2`。两个 ID 都有回执，普通 `check` 返回 0。复核会标出新调用和原调用的两条回执。应查服务端幂等记录，确定有没有重复副作用。两个不同 ID 本身不能证明重复扣款。
3. 退出 1。第 4 行的 MCP 回执来自另一服务器。报告保留未决 ID，并给出 `item_identity_changed`，没有泄露参数或服务器名。

## 接入自动化测试

```sh
if ./turnprobe review --json --session cart --at 3 examples/retry.jsonl > review.json; then
  echo "核对通过"
else
  rc=$?
  if [ "$rc" -eq 1 ]; then
    echo "保留 review.json 供人工核对"
  else
    echo "输入或输出失败，丢弃不完整的报告" >&2
  fi
  exit "$rc"
fi
```

工程应把报告写入受限的临时目录。会话和调用 ID 原样保留，不能把它当作匿名化输出。退出 1 是一份完整的待查报告，退出 2 时不要消费 stdout。SDK 入口为 `@turnprobe.review(input, session="cart", at=3)`，Codex 模式另传 `codex=true`。返回值含以下字段。

| 字段 | 说明 |
| --- | --- |
| `schema` | 固定为 `turnprobe/review-v1` |
| `before`、`after` | 两份兼容 `check` 的摘要。前者只采信前 N 行，后者覆盖完整输入。各自包含问题、缺口和会话状态，`steps` 为空 |
| `changes` | 按调用原始行排序。只列当时未决、随后新增、先前结果被撤回的调用 |
| `issues` | 比较自身的问题。超出物理文件末尾报 `bad_checkpoint`。CLI 对非规范整数及 1–100000 之外的参数直接返回 2 |
| `clear` | 检查点存在且能找到会话、完整审计干净、当时未决项都已成功闭环，期间没有新调用或撤回。满足时退出 0 |

每项包括 `id`、`call_line`、`previous`、`current`、`previous_result_line` 和 `result_line`。行号 0 表示没有采信的回执。前态 `absent` 表示当时尚未看到这次调用，后态 `withdrawn` 表示调用本身已退出可信前缀。其余状态为 `pending`、`ok`、`error`。若迟到冲突只撤回结果，原成功会变回 `pending`，原回执行号保留在 `previous_result_line`。冲突位置见 `after.sessions[].findings`。

`clear` 只回答检查点之后的复核问题。此前已明确归档的工具失败不会重新拦截。要求整个会话的全部工具都成功时，另检查 `after.sessions[0].errors`。掉线后正常创建的新任务也会触发人工核对。没有改变既有 `check` 和 `replay` 的退出约定。任何返回值都不授权自动重试。

## 实现边界

同一输入只解码一次。对选中会话截取早期事件，分别按两个可见范围计算冲突、全局屏障和状态转移。Codex 无法确定边界时停止解释后续记录。若需判断检查点是否越界，额外只数物理行。只比较两份已采信步骤，用会话内的唯一 ID 关联回执。步骤用于内存索引，最终只输出摘要与变化。

CLI 对完整输入限制 16 MiB，SDK 由调用方限制字节数。两者都受十万行等 [协议边界](PROTOCOL.md) 限制。空间 O(n)，最坏排序 O(n log n)，未持久化状态，不合并分卷，也不能审计两个独立文件的共同历史。回执真实性、幂等键和服务端业务结果需要调用方核查。
