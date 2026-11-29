# MoonHTTP

**纯 MoonBit 的 HTTP/1.1、HPACK 与 HTTP/2 协议核心，附带 native CLI、WASM 抓包检查器和可复现外部对拍。**

MoonHTTP 不依赖外部分析进程：请求/响应解析、chunked framing、RFC 7541 Huffman 与动态表、HTTP/2 帧编解码、多路复用状态机和窗口检查都在 MoonBit 核心中完成，可同时构建为 native 与 WASM。

## 快速开始

```bash
moon update
moon check --deny-warn
moon test -j 1
moon build --target native --release cmd/main

bin=_build/native/release/build/cmd/main/main.exe
$bin h1-parse fixtures/h1_request.bin
$bin h2-frames fixtures/h2_frames.bin
$bin hpack-encode ':method=GET' ':scheme=https' ':authority=example.com' ':path=/'
$bin hpack-decode 828684418cf1e3c2e5f23a6ba0ab90f4ff
$bin bench --streams 64 --bytes 1048576
```

所有命令输出 JSON，便于脚本消费与截图演示。

## 浏览器演示

```bash
bash web/build.sh
cd web
python -m http.server 8080
```

打开 `http://127.0.0.1:8080`，粘贴 H1 请求或 H2 帧的十六进制字节，解析在 MoonBit WASM 核心中执行。页面明确标注浏览器 Demo 不创建原始 TCP/TLS 连接。

```bash
node test/web_node_check.mjs
```

## 已实现

- HTTP/1.1 请求/响应解析与编码、pipeline consumed、chunked 与 trailer、重复/负 Content-Length 检查、TE+CL 冲突拒绝、header 数量与行宽限制。
- RFC 7541 整数、字符串、Huffman 编解码、静态表、动态表、Never-Indexed、表大小更新与淘汰。
- HTTP/2 帧头、SETTINGS、HEADERS/DATA、PADDED、PRIORITY 跳过、CONTINUATION、RST_STREAM、PING、GOAWAY、WINDOW_UPDATE、未知帧忽略。
- 客户端/服务端流编号、多路复用流状态、连接与流窗口、溢出检查、MAX_FRAME_SIZE 分帧。
- native CLI、WASM Demo、Node smoke、Python 外部对拍和随机字节变异测试。

## 验证

| 检查 | 结果 |
|---|---|
| MoonBit 测试 | **22/22** |
| python-hpack 双向对拍 | Huffman/raw/Never-Indexed/表大小更新通过 |
| hyperframe H2 帧对拍 | SETTINGS/DATA/PING/WINDOW_UPDATE 通过 |
| Python `http.client` H1 响应对拍 | 通过 |
| 随机字节变异 | 200 组 × H1/H2/HPACK，无 panic |
| native + WASM + Node smoke | 通过 |
| H2 基准 | 64 流 × 1 MiB，4096 帧，中位约 19.0 万帧/秒 |

原始证据见 `submission/EVIDENCE.md` 与 `submission/evidence/`。

```bash
python3 -I scripts/crosscheck.py
node test/web_node_check.mjs
```

## 边界

- 不实现 TLS 握手、TCP socket 服务、HTTP/2 server push 或 HPACK 动态表跨进程持久化。
- `send_data` 要求窗口一次性覆盖全部输入；调用方负责在需要时发送 WINDOW_UPDATE。
- H2 核心按“完整帧”工作；`CONTINUATION` 在连接对象内组装，但不提供自动 socket 读写循环。
- 当前环境 curl 未编译 HTTP/2，且未安装 h2spec，因此没有声称 h2spec 或 curl HTTP/2 全通过；使用 python-hpack、hyperframe 与协议单测作为可复现替代证据。

## 许可证

Apache-2.0。依赖 `moonbitlang/x` 0.5.6（Apache-2.0）提供文件、环境与进程辅助。
