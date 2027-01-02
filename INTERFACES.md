# MoonHTTP 接口契约（v2）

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

### H1 诊断

```mbt
pub(all) struct BodyDiagnostic {
  framing : String
  length : Int
  preview : String
  preview_hex : String
}
pub(all) struct ChunkDiagnostic { size : Int, preview : String, preview_hex : String }
pub(all) struct H1Issue { code : String, message : String, offset : Int }
pub(all) struct H1Diagnostic {
  message_type : String
  start_line : String
  verb : String
  target : String
  version : String
  status : Int
  reason : String
  headers : Array[Header]
  body : BodyDiagnostic
  chunks : Array[ChunkDiagnostic]
  trailers : Array[Header]
  consumed : Int
  remaining : Int
  issue : H1Issue?
}
pub fn inspect_request(data : Bytes) -> H1Diagnostic
pub fn inspect_response(data : Bytes) -> H1Diagnostic
pub fn inspect(data : Bytes) -> H1Diagnostic
```

- `inspect` 在核心内自动识别 request/response。
- `framing` 为 `content-length`、`chunked`、`none` 或错误时的 `unknown`。
- preview 最多 256 字节；错误 offset 对 start line、header、length、chunk 冲突、截断给出稳定位置。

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

### HPACK 诊断

```mbt
pub(all) struct HpackTableEntry { index : Int, name : String, value : String, size : Int }
pub(all) struct HpackEvent {
  mut index : Int
  mut kind : String
  mut table : String
  mut table_index : Int
  mut name : String
  mut value : String
  mut name_huffman : Bool
  mut value_huffman : Bool
  mut indexed_name : Bool
  mut incremental : Bool
  mut table_action : String
}
pub(all) struct HpackIssue { code : String, message : String, offset : Int }
pub(all) struct HpackDiagnostic {
  operation : String
  headers : Array[@h1.Header]
  encoded : Bytes
  table_size : Int
  dynamic_size : Int
  dynamic_before : Array[HpackTableEntry]
  dynamic_after : Array[HpackTableEntry]
  events : Array[HpackEvent]
  issue : HpackIssue?
}
pub fn encode_diagnostic(encoder : Encoder, headers : Array[@h1.Header]) -> HpackDiagnostic
pub fn decode_diagnostic(decoder : Decoder, data : Bytes) -> HpackDiagnostic
```

- `kind` 为 `indexed`、`literal`、`table-size`。
- `table` 为 `static`、`dynamic`、`none`；`table_action` 为 `insert`、`clear`、`resize`、`none`。
- Huffman 标记区分 name/value；错误诊断保留部分 events 与错误 offset。

## H2（`@moonhttp.h2`）

```mbt
pub(all) enum FrameType {
  Data, Headers, Priority, RstStream, Settings, PushPromise,
  Ping, GoAway, WindowUpdate, Continuation, Unknown(Int)
}
pub(all) struct Frame { kind : FrameType, flags : Int, stream_id : Int, payload : Bytes }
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
pub fn Connection::send_data(self : Connection, stream_id : Int, data : Bytes, end_stream : Bool) -> Array[Frame] raise H2Error
pub fn Connection::take_frames(self : Connection) -> Array[Frame]
```

- 32 位 stream id 保留位必须为 0；窗口更新不能溢出。
- 支持 SETTINGS、HEADERS/DATA、PADDED、PRIORITY 跳过、CONTINUATION、RST_STREAM、PING、GOAWAY、WINDOW_UPDATE。
- 未知帧类型按 RFC 7540 忽略并保留类型值，供抓包工具显示。
- `send_data` 按对端 MAX_FRAME_SIZE 分帧，并要求连接与流窗口一次性覆盖全部输入。

### H2 快照与 trace

```mbt
pub(all) struct StreamSnapshot {
  id : Int
  state : StreamState
  send_window : Int64
  recv_window : Int64
}
pub(all) struct ConnectionSnapshot {
  state : String
  send_window : Int64
  recv_window : Int64
  initial_window_size : Int64
  peer_max_frame_size : Int
  next_stream_id : Int
  continuation_stream : Int?
  streams : Array[StreamSnapshot]
}
pub(all) struct FrameSnapshot {
  index : Int
  offset : Int
  kind : FrameType
  flags : Int
  stream_id : Int
  length : Int
  payload : Bytes
  payload_preview : String
}
pub(all) struct FrameTrace {
  index : Int
  offset : Int
  frame : FrameSnapshot
  before : ConnectionSnapshot
  after : ConnectionSnapshot
  events : Array[Event]
  settings : Array[(Int, Int)]
}
pub(all) struct H2Issue { code : String, message : String, offset : Int }
pub(all) struct H2Diagnostic {
  frames : Array[FrameSnapshot]
  trace : Array[FrameTrace]
  connection : ConnectionSnapshot
  issue : H2Issue?
}
pub fn Connection::snapshot(self : Connection) -> ConnectionSnapshot
pub fn trace_frames(self : Connection, data : Bytes) -> H2Diagnostic
```

- `snapshot` 只读，不修改连接；streams 按 id 升序。
- `trace_frames` 在核心内逐帧解析、调用状态机并记录前后快照；前端不推算窗口或流状态。
- Connection state 为 `open`、`continuation`、`goaway`；错误 offset 指向当前帧起点。

## CLI / Demo

```text
moonhttp h1-parse FILE [--response]
moonhttp h2-frames FILE
moonhttp hpack-encode NAME=VALUE...
moonhttp hpack-decode HEX
moonhttp bench [--streams N] [--bytes N]

moonhttp-web h1 HEX
moonhttp-web h2 HEX
moonhttp-web xray h1 HEX
moonhttp-web xray h2 HEX
moonhttp-web xray hpack HEX
moonhttp-web xray hpack-encode NAME=VALUE...
```

TLS 边界：核心只处理明文 octet stream 与完整帧/消息，不实现 TLS 握手、TCP socket 服务或浏览器原始 H2 连接。

## WASM / `moonhttp-web-v2`

- 统一信封：`protocol`、`kind`、`ok`、`input_hex`、`result`、`error`。
- H1 result：`message_type`、`start_line`、`headers`、`framing`、`body`、`chunks`、`trailers`、`consumed`、`remaining`。
- H2 result：`frame_count`、`frames`、`trace`、`settings`、`connection`、`streams`。
- HPACK result：`operation`、`headers`、`encoded_hex`、`table_size`、`dynamic_size`、`dynamic_before`、`dynamic_after`、`events`。
- error：`domain`、`code`、`message`、`offset`。

WASM 不直接拥有 TCP/TLS；`web/app.mjs` 只把核心 JSON 转成视图模型，不实现 HTTP/HPACK 语义。


## v0.3.0 新增接口

H1（`@h1`）：
- `parse_request_pipeline(Bytes) -> Array[Request]` / `parse_response_pipeline(Bytes) -> Array[Response]`
- `encode_request_chunked(Request, Int) -> Bytes` / `encode_response_chunked(Response, Int) -> Bytes`
- `keep_alive(String, Array[Header]) -> Bool`

H2（`@h2`）：
- `StreamState::ReservedLocal`、`StreamState::ReservedRemote`；`Event::PushPromise(Int, Int, Array[@h1.Header])`
- `Connection::send_settings(Array[(Int, UInt32)]) -> Array[Frame]`
- `Connection::goaway(Int, Int, Bytes) -> Array[Frame]`
- `Connection::push_promise(Int, Array[@h1.Header]) -> Array[Frame]`
- `Connection::send_data_stream(Int, Bytes, Bool) -> (Array[Frame], Int)`
- `Connection::enable_auto_window_update() -> Unit`
- `Connection` 新增字段：`local_goaway`、`auto_window_update`、`pending_settings_acks`、`continuation_promised`


## v0.4.0 新增接口

H1（`@h1`）：
- `parse_response` 对 1xx/204/304 返回空 body，consumed 为头部结束偏移。

H2（`@h2`）：
- `Connection::send_headers(Int, Array[@h1.Header], Bool) -> Array[Frame]`
- `Connection::send_request(Array[@h1.Header], Bytes) -> (Int, Array[Frame])`
- `Connection::send_response(Int, Array[@h1.Header], Bytes) -> Array[Frame]`
- `H2Error::Refused`；`Connection` 字段 `peer_max_concurrent_streams : Int?`
- SETTINGS 标识：1=HEADER_TABLE_SIZE、2=ENABLE_PUSH、3=MAX_CONCURRENT_STREAMS、4=INITIAL_WINDOW_SIZE、5=MAX_FRAME_SIZE、6=MAX_HEADER_LIST_SIZE

HPACK（`@hpack`）：
- `encode_table_size_update(Int) -> Bytes`
- `Encoder::set_table_size(Int) -> Bytes`（`Encoder.max_table_size` 现为可变）

CLI：
- `moonhttp h2-exchange [PATH] [BODY]`
