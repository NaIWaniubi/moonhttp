# MoonHTTP 接口契约（v1）

## H1（`@moonhttp.h1`）

```mbt
pub(all) struct Header { name : String, value : String }
pub(all) struct Request {
  verb : String
  target : String
  version : String
  headers : Array[Header]
  body : Bytes
}
pub(all) struct Response {
  status : Int
  reason : String
  version : String
  headers : Array[Header]
  body : Bytes
}
pub fn parse_request(data : Bytes) -> (Request, Int) raise HttpError
pub fn parse_response(data : Bytes) -> (Response, Int) raise HttpError
pub fn encode_request(request : Request) -> Bytes
pub fn encode_response(response : Response) -> Bytes
```

- 返回 consumed 字节数，支持 pipeline 剩余数据。
- header 名称大小写不敏感；拒绝 CR/LF 注入、非法或重复冲突的 Content-Length、负长度、TE+CL 组合。
- chunked 严格校验 chunk size、扩展、CRLF、终止块和 trailer 名称。
- 请求行/响应行、header 行、chunk 行均有长度上限；header 数量最多 100。

## HPACK（`@moonhttp.hpack`）

```mbt
pub(all) struct Encoder {
  mut dynamic : Array[@h1.Header]
  mut dynamic_size : Int
  max_table_size : Int
  mut next_index : Int
}
pub(all) struct Decoder {
  mut dynamic : Array[@h1.Header]
  mut dynamic_size : Int
  mut max_table_size : Int
  mut next_index : Int
}
pub fn Encoder::new(max_table_size : Int) -> Encoder
pub fn Decoder::new(max_table_size : Int) -> Decoder
pub fn encode(encoder : Encoder, headers : Array[@h1.Header]) -> Bytes
pub fn decode(decoder : Decoder, data : Bytes) -> Array[@h1.Header] raise HpackError
```

- 实现 RFC 7541 整数、字符串、Huffman 编解码、静态/动态表、增量索引、Never-Indexed 与动态表大小更新。
- 编码器默认输出 Huffman 字符串；解码器同时接受 Huffman 与原始字符串。
- 动态表有界；超大条目会清空旧表，淘汰按最旧条目进行。

## H2（`@moonhttp.h2`）

```mbt
pub(all) enum FrameType {
  Data, Headers, Priority, RstStream, Settings, PushPromise,
  Ping, GoAway, WindowUpdate, Continuation, Unknown(Int)
}
pub(all) struct Frame {
  kind : FrameType
  flags : Int
  stream_id : Int
  payload : Bytes
}
pub(all) struct Stream {
  id : Int
  mut state : StreamState
  mut send_window : Int64
  mut recv_window : Int64
}
pub(all) enum Event {
  Headers(Int, Array[@h1.Header])
  Data(Int, Bytes)
  Reset(Int, Int)
  GoAway(Int, Int, Bytes)
  Settings(Array[(Int, Int)])
  WindowUpdate(Int, Int)
}
pub fn Connection::new(is_client : Bool) -> Connection
pub fn Connection::handle_frame(self : Connection, frame : Frame) -> Array[Event] raise H2Error
pub fn Connection::open_stream(self : Connection, headers : Array[@h1.Header]) -> Int raise H2Error
pub fn Connection::send_data(
  self : Connection,
  stream_id : Int,
  data : Bytes,
  end_stream : Bool,
) -> Array[Frame] raise H2Error
pub fn Connection::take_frames(self : Connection) -> Array[Frame]
```

- 32 位 stream id 保留位必须为 0；窗口更新不能溢出。
- 支持 SETTINGS、HEADERS/DATA、PADDED、PRIORITY 跳过、CONTINUATION、RST_STREAM、PING、GOAWAY、WINDOW_UPDATE。
- 未知帧类型按 RFC 7540 忽略并保留类型值，供抓包工具显示。
- `send_data` 按对端 MAX_FRAME_SIZE 分帧，并要求连接与流窗口一次性覆盖全部输入。
- 事件包括 Headers/Data/Reset/GoAway/Settings/WindowUpdate。

## CLI / Demo

```text
moonhttp h1-parse FILE [--response]
moonhttp h2-frames FILE
moonhttp hpack-encode NAME=VALUE...
moonhttp hpack-decode HEX
moonhttp bench [--streams N] [--bytes N]
```

TLS 边界：核心只处理明文 octet stream 与完整帧/消息，不实现 TLS 握手、TCP socket 服务或浏览器原始 H2 连接。

## WASM

`src/web` 将 H1/HPACK/H2 核心编到 WASM；浏览器 Demo 接受十六进制抓包字节并显示解析结果。WASM 不直接拥有 TCP/TLS。
