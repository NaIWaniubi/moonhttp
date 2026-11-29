# MoonHTTP 接口契约（v1）

## H1（`@moonhttp.h1`）

```mbt
pub struct Header { name : String, value : String }
pub struct Request {
  method : String
  target : String
  version : String
  headers : Array[Header]
  body : Bytes
}
pub struct Response {
  status : Int
  reason : String
  version : String
  headers : Array[Header]
  body : Bytes
}
pub fn parse_request(data : Bytes) -> Result[(Request, Int), HttpError] raise
pub fn parse_response(data : Bytes) -> Result[(Response, Int), HttpError] raise
pub fn encode_request(req : Request) -> Bytes
pub fn encode_response(resp : Response) -> Bytes
```

- 返回 consumed 字节数，支持 pipeline 剩余数据。
- header 名称大小写不敏感；拒绝 CR/LF 注入、非法 Content-Length、TE+CL 冲突。
- chunked 严格校验 chunk size、扩展、CRLF、终止块和 trailer。

## HPACK（`@moonhttp.hpack`）

```mbt
pub struct Encoder { mut dynamic : DynamicTable }
pub struct Decoder { mut dynamic : DynamicTable }
pub fn Encoder::new(max_table_size : Int) -> Encoder
pub fn Decoder::new(max_table_size : Int) -> Decoder
pub fn encode(encoder : Encoder, headers : Array[Header]) -> Bytes raise HpackError
pub fn decode(decoder : Decoder, data : Bytes) -> Result[Array[Header], HpackError> raise
```

实现 RFC 7541 整数、字符串、Huffman、静态/动态表；动态表有界。

## H2（`@moonhttp.h2`）

```mbt
pub enum FrameType { Data, Headers, Priority, RstStream, Settings, PushPromise, Ping, GoAway, WindowUpdate, Continuation }
pub struct Frame { kind : FrameType, flags : Int, stream_id : Int, payload : Bytes }
pub struct Stream { id : Int, state : StreamState, send_window : Int64, recv_window : Int64 }
pub struct Connection {
  streams : HashMap[Int, Stream]
  mut encoder : Encoder
  mut decoder : Decoder
}
pub fn Connection::new(is_client : Bool) -> Connection
pub fn Connection::handle_frame(self : Connection, frame : Frame) -> Array[Event] raise H2Error
pub fn Connection::open_stream(self : Connection, headers : Array[Header]) -> Result[Int, H2Error] raise
pub fn Connection::send_data(self : Connection, stream_id : Int, data : Bytes, end_stream : Bool) -> Array[Frame] raise H2Error
```

- 32 位 stream id 保留位必须为 0；窗口更新不能溢出。
- 事件包括 Headers/Data/Reset/GoAway/Settings/WindowUpdate。

## CLI / Demo

```text
moonhttp echo --listen 127.0.0.1:8080
moonhttp h1-parse FILE
moonhttp h2-frames FILE
moonhttp bench --streams N --bytes N
```

TLS 边界：核心只处理明文 octet stream；`tls` 示例委托外部进程或平台，不在 MoonBit 内实现握手。

## WASM

构建 H1/HPACK/H2 核心到 WASM；浏览器 Demo 展示帧解析和 fetch 差异，不声称浏览器可创建原始 H2 socket。
