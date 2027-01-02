# MoonHTTP 申报书底稿

## 项目名称

MoonHTTP — 纯 MoonBit HTTP/1.1 + HTTP/2 协议栈与抓包检查器

## 痛点

MoonBit 生态缺少可嵌入、可审计、可编 WASM 的 HTTP 协议实现。项目往往要么调用外部进程，要么把解析、压缩和状态机混在平台绑定层，难以在 native 与浏览器复用同一套正确性证据。

## 方案

实现 HTTP/1.1 消息解析/chunked/pipeline、RFC 7541 HPACK（含 Huffman 与动态表）、HTTP/2 帧编解码/多路复用/流控，并提供 native CLI 与 WASM 十六进制抓包检查器。TLS 与 socket 明确作为平台边界，不伪造密码学或网络能力。

## 生态增量

- 协议核心纯 MoonBit，一份代码同时构建 native 与 WASM。
- HPACK 使用 RFC Huffman 码表，动态表淘汰、Never-Indexed、表大小更新均可验证。
- H2 支持 CONTINUATION、SETTINGS、窗口溢出检查与未知帧忽略。
- CLI 输出稳定 JSON，适合教学、调试、抓包复盘和 CI。
- 外部对拍使用 python-hpack、hyperframe、Python `http.client`，不依赖自证测试。

## 验证

- 72/72 MoonBit 测试通过（含 v0.4.0 发送 API、RFC SETTINGS 映射、并发限流、HPACK 表调整与 H1 无体状态 8 条）。
- python-hpack 双向对拍覆盖 Huffman、raw、Never-Indexed、表大小更新。
- hyperframe 生成 SETTINGS/DATA/PING/WINDOW_UPDATE，MoonHTTP 解析一致。
- 200 组随机字节分别进入 H1/H2/HPACK，无 panic。
- native、WASM、Node smoke 与 clean clone 通过。
- 64 流 × 1 MiB H2 基准中位约 19.0 万帧/秒。

## 演示

`moonhttp h1-parse` 解析真实请求文件；`h2-frames` 可视化帧；`hpack-encode/decode` 展示压缩块；WASM 页面允许粘贴抓包十六进制并即时查看 JSON。

## 0.4.0 迭代升级

- HTTP/2 发送侧：`send_headers`（含 CONTINUATION）、`send_request`、`send_response`；CLI `h2-exchange`。
- 将 SETTINGS 标识对齐 RFC 7540（1=HEADER_TABLE_SIZE、3=MAX_CONCURRENT_STREAMS、5=MAX_FRAME_SIZE），强制 `MAX_CONCURRENT_STREAMS`（`H2Error::Refused`）。
- HPACK 动态表大小更新编码与编码器重设大小。
- HTTP/1.x 1xx/204/304 无响应体语义。

## 0.3.0 迭代升级

- HTTP/1.x：`parse_request_pipeline`/`parse_response_pipeline`、`encode_request_chunked`/`encode_response_chunked`、`keep_alive`。
- HTTP/2：`push_promise`（含 CONTINUATION 拆分）、客户端 PUSH_PROMISE 处理与承诺流状态、`goaway` 优雅关闭、`send_settings` + ACK 跟踪。
- 流控：`send_data_stream` 按连接/流窗口与 MAX_FRAME_SIZE 自动分帧并返回已发送字节数；`enable_auto_window_update` 自动排队 WINDOW_UPDATE。
- CLI 增加 `h1-pipeline`、`h2-push`。

## 边界

不实现 TLS、TCP 服务循环、HPACK 动态表持久化；`send_data` 仍要求窗口一次性覆盖全部输入（流式请用 `send_data_stream`）；自动 WINDOW_UPDATE 需显式开启。当前环境没有 h2spec，README 与证据明确记录，未以部分结果冒充完整互操作认证。
