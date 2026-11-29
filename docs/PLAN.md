# MoonHTTP 实施计划

## 目标

纯 MoonBit HTTP/1.1 + HTTP/2 栈：完整 H1 解析、chunked/pipeline、HPACK、H2 帧/多路复用/流控、回显服务、抓包可视化。TLS 明确委托给平台/调用方，不自造密码学。

## 切片

1. **S0 契约**：消息模型、错误、流式接口、TLS 边界。
2. **S1 H1**：请求/响应解析、header 大小限制、chunked、keep-alive、pipeline。
3. **S2 HPACK**：静态/动态表、Huffman、整数/字符串编码、RFC 7541 向量。
4. **S3 H2**：帧、SETTINGS、HEADERS/DATA、多路复用、流控、RST/GOAWAY。
5. **S4 服务/客户端**：回显服务、连接状态机、事件 API。
6. **S5 CLI/抓包**：本地回显、H2/H1 冒烟、帧可视化。
7. **S6 WASM**：浏览器 fetch 差异文档；WASM 不直接拥有 TCP/TLS。

## 验收断言

| ID | 断言 |
|---|---|
| HT-A1 | check/test/native/WASM 全绿 |
| HT-A2 | H1 黄金向量覆盖 chunked/pipeline/负例 |
| HT-A3 | HPACK RFC 7541 向量通过 |
| HT-A4 | h2spec 通过或逐条记录不支持项 |
| HT-A5 | curl 与 Chrome 互操作 |
| HT-A6 | 流式解析峰值内存不随连接数线性增长 |
| HT-A7 | 抓包可视化可复现 |

## 风险与回滚

- TLS 不在核心；native 示例可委托系统代理或明文回环。
- h2spec 版本和跳过项必须保存；不得用“部分通过”冒充全通过。
- 流控/窗口溢出必须返回协议错误，不能静默回绕。
