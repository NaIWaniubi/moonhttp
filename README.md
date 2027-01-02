# MoonHTTP

**纯 MoonBit 的 HTTP/1.1、HPACK 与 HTTP/2 协议核心，附带 native CLI、WASM 协议状态机 X-Ray 和可复现外部对拍。**

MoonHTTP 不依赖外部分析进程：请求/响应解析、chunked framing、RFC 7541 Huffman 与动态表、HTTP/2 帧编解码、多路复用状态机和窗口检查都在 MoonBit 核心中完成，可同时构建为 native 与 WASM。`moonhttp-web-v2` 实验室只渲染核心诊断 API 返回的快照、事件和错误，不在 JavaScript 中重写 HTTP/HPACK 语义。

v0.3.0 增加 HTTP/1.x 流水线解析与 chunked 编码、`keep_alive` 判定，以及 HTTP/2 PUSH_PROMISE 服务端推送（含 CONTINUATION）、GOAWAY 优雅关闭、SETTINGS 发送与 ACK 跟踪、流控感知的 `send_data_stream` 和可选的自动 WINDOW_UPDATE。v0.4.0 增加 HTTP/2 头块与请求/响应发送 API（`send_headers`/`send_request`/`send_response`）、RFC 7540 SETTINGS 标识映射与 `MAX_CONCURRENT_STREAMS` 限流、HPACK 动态表大小更新编码，以及 HTTP/1.x 1xx/204/304 无响应体语义。

## 快速开始

模块已发布到 mooncakes.io：`moon add NaIWaniubi/moonhttp`（库用法）；CLI 可按下面步骤从源码构建。

```bash
moon update
moon check
moon test -j 1
moon build --target native --release cmd/main

bin=_build/native/release/build/cmd/main/main.exe
$bin h1-parse fixtures/h1_request.bin
$bin h2-frames fixtures/h2_frames.bin
$bin hpack-encode ':method=GET' ':scheme=https' ':authority=example.com' ':path=/'
$bin hpack-decode 828684418cf1e3c2e5f23a6ba0ab90f4ff
$bin bench --streams 64 --bytes 1048576
$bin h1-pipeline fixtures/h1_pipeline.bin
$bin h2-push /asset.js
$bin h2-exchange /hello "hello moonbit"
```

所有 native 命令输出 JSON，便于脚本消费与截图演示。

## 协议状态机 X-Ray（v2）

WASM 桥接协议名为 `moonhttp-web-v2`，统一信封为：

```json
{
  "protocol": "moonhttp-web-v2",
  "kind": "h1|h2|hpack",
  "ok": true,
  "input_hex": "…",
  "result": {},
  "error": null
}
```

错误对象包含 `domain`、`code`、`message`、`offset`。核心诊断入口：

```text
moonhttp-web xray h1 HEX
moonhttp-web xray h2 HEX
moonhttp-web xray hpack HEX
moonhttp-web xray hpack-encode NAME=VALUE...
```

- **H1**：自动识别 request/response，返回 start line、headers、`content-length`/`chunked`/`none` framing、consumed、remaining、body preview、chunks 与 trailers。
- **H2**：逐帧返回 type/flags/stream id/length/payload preview，并由核心生成前后 Connection 快照、events、SETTINGS、stream states 与 flow-control windows。
- **HPACK**：返回 decoded headers、动态表前后快照、table size、indexed/literal/table-size 事件与 Huffman 标记；编码路径返回编码字节和编码侧动态表诊断。

### 浏览器实验室

```bash
bash web/build.sh
node web/serve.mjs 8080
```

打开 `http://127.0.0.1:8080`。页面提供：

- H1 请求、H1 响应、chunked、H2 多帧、HPACK 动态表真实字节预设；
- 帧单步、状态机时间线、连接/流窗口快照；
- HPACK 动态表前后可视化与 indexed/literal 事件；
- 原始字节视图与完整 JSON；
- 中文响应式布局、可见焦点、`prefers-reduced-motion` 支持、无外部 CDN。

浏览器 Demo 不创建原始 TCP/TLS 连接。

### Node 契约

```bash
node test/web_v2_ui_check.mjs
node test/web_v2_node_check.mjs
node test/web_node_check.mjs
```

`web_v2_ui_check.mjs` 验证前端只渲染核心信封、预设、错误模型与可访问性约束；`web_v2_node_check.mjs` 在构建后验证真实 WASM 核心的旧协议兼容、H1 chunked、H2 多帧、HPACK 动态表与畸形输入错误模型。

## 已实现

- HTTP/1.1 请求/响应解析与编码、pipeline consumed、chunked 与 trailer、重复/负 Content-Length 检查、TE+CL 冲突拒绝、header 数量与行宽限制。
- H1 诊断 API：消息类型、start line、framing、body preview、chunks、trailers、错误码与 offset。
- RFC 7541 整数、字符串、Huffman 编解码、静态表、动态表、Never-Indexed、表大小更新与淘汰。
- HPACK 诊断 API：动态表前后快照、table size、indexed/literal/table-size 事件、Huffman 标记与错误 offset。
- HTTP/2 帧头、SETTINGS、HEADERS/DATA、PADDED、PRIORITY 跳过、CONTINUATION、RST_STREAM、PING、GOAWAY、WINDOW_UPDATE、未知帧忽略。
- H2 只读 `Connection::snapshot` 与逐帧 `trace_frames`：前后连接快照、流状态、窗口、事件与错误 offset。
- 客户端/服务端流编号、多路复用流状态、连接与流窗口、溢出检查、MAX_FRAME_SIZE 分帧。
- native CLI、WASM Demo、Node smoke、Python 外部对拍和随机字节变异测试。
- v0.3.0 H1：`parse_request_pipeline` / `parse_response_pipeline` 解析同一缓冲区的多条消息；`encode_request_chunked` / `encode_response_chunked` 生成 chunked 报文（自动替换 Content-Length）；`keep_alive(version, headers)` 按 HTTP/1.0/1.1 与 Connection 头判定持久连接。
- v0.3.0 H2：`push_promise` 发送 PUSH_PROMISE（头块超 `peer_max_frame_size` 时自动拆 CONTINUATION），客户端 `handle_frame` 返回 `Event::PushPromise` 并把承诺流置为 `ReservedRemote`；`goaway` 优雅关闭并拒绝新流；`send_settings` 发送 SETTINGS 并跟踪 ACK；`send_data_stream` 按连接/流窗口与 MAX_FRAME_SIZE 自动分帧并返回已发送字节数；`enable_auto_window_update` 在接收窗口降到一半时自动排队 WINDOW_UPDATE。
- v0.4.0 发送 API：`send_headers` 编码头块（超 `peer_max_frame_size` 自动拆 CONTINUATION，END_STREAM 置于首帧）；`send_request`（客户端）/`send_response`（服务端）一次完成 HEADERS + DATA；`h2-exchange` CLI 演示完整一次往返。
- v0.4.0 协议对齐：SETTINGS 标识按 RFC 7540 映射（1=`HEADER_TABLE_SIZE`、2=`ENABLE_PUSH`、3=`MAX_CONCURRENT_STREAMS`、4=`INITIAL_WINDOW_SIZE`、5=`MAX_FRAME_SIZE`、6=`MAX_HEADER_LIST_SIZE`）；`MAX_CONCURRENT_STREAMS` 在 `open_stream` 时强制（超限抛 `H2Error::Refused`）；HPACK `Encoder::set_table_size` 输出动态表大小更新并可被 `Decoder` 解码。
- v0.4.0 HTTP/1.x：`parse_response` 对 1xx、204、304 返回空响应体并按头结束位置计 consumed，保留 `Content-Length` 元数据。

## 验证

| 检查 | 结果 |
|---|---|
| MoonBit 测试 | **72/72**（52 base + 12 v0.3.0 + 8 v0.4.0 upgrade tests） |
| python-hpack 双向对拍 | Huffman/raw/Never-Indexed/表大小更新通过 |
| hyperframe H2 帧对拍 | SETTINGS/DATA/PING/WINDOW_UPDATE 通过 |
| Python `http.client` H1 响应对拍 | 通过 |
| 随机字节变异 | 200 组 × H1/H2/HPACK，无 panic |
| native + WASM + Node smoke | v1 与 v2 通过 |
| v2 Node UI 契约 | **6/6 passed** |
| v2 WASM 核心契约 | **14/14 passed**（旧协议 + v2 UI + v2 核心） |
| 浏览器 X-Ray | **passed**：H2 逐帧、HPACK 动态表、移动端溢出 0 |
| v0.3.0 H1 流水线 / chunked / keep-alive | `src/h1/h1_upgrade_test.mbt` 5 条通过 |
| v0.3.0 H2 push / GOAWAY / SETTINGS ACK / 流控 | `src/h2/h2_upgrade_test.mbt` 7 条通过 |
| v0.4.0 H1 无体状态 / H2 收发 / 并发限流 / HPACK 表调整 | 8 条升级测试通过（h1/h2/hpack 各 `*_upgrade2_test.mbt`） |

原始证据见 `submission/EVIDENCE.md` 与 `submission/evidence/`。v2 的 MoonBit check/test/native/WASM 已由主线程实际运行并通过。

## 边界

- 不实现 TLS 握手、TCP socket 服务循环或 HPACK 动态表跨进程持久化；PUSH_PROMISE 已在核心中实现（含 CONTINUATION）。
- `send_request`/`send_response` 的 `body` 在初始流窗口（65,535 字节）内一次发完；更大 body 请使用 `send_data_stream` 并在 WINDOW_UPDATE 后继续。`Encoder::set_table_size` 应不超过对端通告的 `HEADER_TABLE_SIZE`（本实现 Decoder 默认上限 4096）。
- HTTP/1.1 的 1xx/204/304 按无响应体解析；HEAD 请求对应的响应仍按普通响应处理（核心不跟踪请求方法）。
- `send_data` 仍要求窗口一次性覆盖全部输入；新 API `send_data_stream` 按窗口与 MAX_FRAME_SIZE 分帧并返回已发送字节数，窗口耗尽时调用方在收到 WINDOW_UPDATE 后继续。
- 自动 WINDOW_UPDATE 默认关闭，需显式调用 `enable_auto_window_update`；它只在接收窗口降到一半时排队更新帧。
- H2 核心按“完整帧”工作；`CONTINUATION` 在连接对象内组装，但不提供自动 socket 读写循环。
- H2 X-Ray 使用服务端视角的 `Connection::new(false)` 接收预设客户端流；任意方向的完整连接仍需调用方提供对应 `is_client`。
- 当前环境 curl 未编译 HTTP/2，且未安装 h2spec，因此没有声称 h2spec 或 curl HTTP/2 全通过。

## v0.4.0 迭代升级
- HTTP/2 发送侧：`send_headers`（CONTINUATION 拆分）、`send_request`、`send_response`，CLI `h2-exchange` 演示一次完整请求/响应往返。
- 协议正确性：SETTINGS 标识按 RFC 7540 修正为 1/2/3/4/5/6，`MAX_CONCURRENT_STREAMS` 强制并新增 `H2Error::Refused`。
- HPACK：`encode_table_size_update` 与 `Encoder::set_table_size`（裁剪动态表并输出 001 前缀更新块）。
- HTTP/1.x：1xx/204/304 无响应体语义，保留 Content-Length 元数据。

## v0.3.0 迭代升级
- HTTP/1.x：多消息流水线解析、chunked 请求/响应编码、持久连接判定。
- HTTP/2：PUSH_PROMISE 双向处理（发送 + 接收 + CONTINUATION）、GOAWAY 优雅关闭、SETTINGS 发送与 ACK 跟踪。
- 流控：`send_data_stream` 按窗口自动分帧并返回已发送字节数；`enable_auto_window_update` 自动排队 WINDOW_UPDATE。
- 新增 CLI 命令 `h1-pipeline` 与 `h2-push`，WASM 诊断输出支持 `PushPromise` 事件与 `reserved-local/remote` 流状态。

## 许可证

Apache-2.0。依赖 `moonbitlang/x` 0.5.6（Apache-2.0）提供文件、环境与进程辅助。
