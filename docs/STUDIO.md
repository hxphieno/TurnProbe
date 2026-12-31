# 断流后的调用复核

当客户端在回执到达前失去连接，先核对服务端是否收到了原调用。Studio 把同一份日志的早期证据与最终证据并排呈现，帮助你找到值得查的 ID 和行号。它不会访问服务端、执行命令或调用模型。

## 打开离线工作台

在候选源码根目录运行。首次安装需要网络连接、curl、tar、SHA-256 工具和可用的系统 C 工具链。固定安装支持 Apple Silicon macOS 与 Linux x86_64，打包页面使用 Python 3.9+ 标准库。

```sh
./scripts/bootstrap.sh
./scripts/studio.sh
```

用桌面 Chrome 直接打开 `_build/studio/TurnProbe.html`。这一个文件已经内嵌编译后的 MoonBit、四份合成样例和开源许可，不需要 HTTP 服务、npm 或浏览器扩展。macOS 可以运行 `open -a "Google Chrome" _build/studio/TurnProbe.html`。如果浏览器策略禁止本地 Worker，请改用 CLI，无需关闭安全策略。

## 从一个案例开始

| 选择 | 操作和应看到的证据 | 原生命令 |
| --- | --- | --- |
| 01 断流后再次调用 | 保持检查点 L3。旧请求 charge 在 L7 才收到回执，新增 charge2 在 L5–L6 已经走完。应查两者是否具有同一业务意图。点击 L7 后，只复核该行之后的变化 | `./turnprobe review --session cart --at 3 examples/retry.jsonl` 退出 1 |
| 02 并行调用与迟到回执 | L5 时 stock 已经结束，charge 仍未决。L6 恢复不代表成功，L7 的回执才让核对通过 | `./turnprobe review --session cart --at 5 examples/reconciled.jsonl` 退出 0 |
| 03 Codex 多轮中断 | 切换 lab:1 与 lab:2。第二轮的 item_3 缺回执，第一轮没有替它闭合。即使第一轮复核通过，整份文件仍需处理 | `./turnprobe replay --codex --session lab:2 examples/codex.jsonl` 退出 1 |
| 04 重复投递与缺号 | 点诊断中的 L3 及关联行 L2。重复的第 2 号事件只计一次，缺少第 3 号，不能采信后面的结束记录 | `./turnprobe replay examples/damaged.jsonl` 退出 1 |

## 导入和读图

1. 选择「导入 JSONL」。标准信封和 Codex exec 单线程流要分别选择对应格式。用文件选择器导入或粘贴 UTF-8 内容，每行一个对象。样例目录中的 disconnect.jsonl 可以测试多个交错会话。
2. 选择会话或轮次。超过 8 个时出现筛选框。横轴按物理行排列，包含空行。横条从发起延伸到回执，橙色斜纹表示最终未决。长度不表示耗时。并发峰值取已采信步骤中未决数量的最大值。
3. 滑动检查点、输入行号或点击蓝色行号。默认定位首个已采信的中断，否则从首个调用或首个步骤开始。左侧时间线始终对应最终可信前缀，右侧对照会重新计算检查点当时的证据。迟到的冲突可能撤回先前采信的结果。
4. 调用超过 5 个时，可筛选 ID 或只看最终未决。源行区分页展示已采信步骤与诊断。被忽略的消息、其他会话和未采信后缀可能没有对应步骤。诊断中的 L0 表示无对应物理行。
5. 核查全局诊断、当前会话的缺号和调用变化。重复投递是同一序号重复出现。潜在重复风险表示检查点前的调用尚无回执时又发起了新 ID。独立的并行工作也可能符合这一条件。请用业务幂等键与服务端事实判断是否产生重复副作用。

「复核通过」只覆盖选中的检查点与会话，不能代替全量检查，也无法证明所有工具均成功。最终失败回执计数与会话中断次数不同。详细规则见[协议](PROTOCOL.md)与[检查点语义](REVIEW.md)。

## 数据边界

- 页面只处理一份最多 2 MiB、10,000 个物理行的输入。超限、无效 UTF-8、空输入会明确报错并清掉旧结果。更大的片段可用 CLI，它最多读取 16 MiB，最多扫描十万行。不要为了绕过限制随意切断调用边界。
- 处理在本地 Worker 内完成。页面不发起 HTTP 请求，不使用本地存储。只向视图传递投影报告，不把消息正文、命令、工具参数或输出作为 HTML 插入。会话和调用 ID 仍可见。输入与截图都应预先脱敏，浏览器扩展、剪贴板和系统内存另受本机环境影响。
- 清空或切换输入会终止原 Worker 并移除旧结果。清空不承诺进行内存安全擦除。程序不会写回导入文件，打包脚本只读取源码和指定的合成样例。不要把真实数据写进 examples。
- Codex 模式支持[已声明的事件子集](PROTOCOL.md#codex-流错误)，每轮独立计数。没有生产方序号时无法证明传输完整性。

## 实现与验证

[桥接包](../studio/bridge.mbt) 仅编译到 JS，直接调用根包的 audit、audit_codex 与 review。[MoonBit 视图投影](../studio/view.mbt) 在采信步骤上配对调用和回执，计算并行峰值、检查点、重叠及撤回。浏览器端负责本地输入、分页、交互和渲染。Native 命令和 MoonCakes 根包的接口没有增加浏览器依赖。

```sh
# Node.js 20+，无需 npm install
./scripts/test.sh
# 在系统已安装桌面 Chrome 时，另行验证实际浏览器
node tests/studio_browser.mjs --screenshots
# 在 Git 检出目录核验发布清单和解压后的独立 MoonBit 消费者
./scripts/package.sh
```

标准回归在有 Node 的环境运行 [CLI 与 JS 对照](../tests/studio.mjs)，GitHub Actions 必须执行该步骤。当前的 CommonJS 产物用于本地单文件 Worker，编译器可能提示仅为 ESM 生成 TypeScript 声明。页面不依赖声明文件。

[浏览器测试](../tests/studio_browser.mjs) 使用管道和临时空配置，单独启动已安装的 Chrome，验证四份案例、文件与粘贴、会话切换、筛选、诊断、恶意载荷、输入限制和清空。可通过 CHROME_BIN 指定 Chrome 可执行文件。可选截图只覆盖内置合成案例，保存在 _build/studio 下。测试检查页面的 HTTP(S) 请求和脚本错误，不代表对整个浏览器或操作系统进行网络审计。

[桌面示例图](studio.png) 由上述测试在 Chrome 实际截取。UI、适配代码、测试和合成案例随仓库使用 MIT 许可。生成的本地 HTML 内附项目许可及 MoonBit core 的 LICENSE、NOTICE。未捆绑外部前端框架、字体、模型或用户数据。
