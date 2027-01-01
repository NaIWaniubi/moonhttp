fn error_json(message : String) -> String {
  let fields : Map[String, Json] = Map([])
  fields["error"] = Json::string(message)
  Json::object(fields).stringify()
}

fn nibble(char : Char) -> Int? {
  let value = char.to_int()
  if value >= 48 && value <= 57 { Some(value - 48) } else if value >= 97 && value <= 102 {
    Some(value - 87)
  } else if value >= 65 && value <= 70 {
    Some(value - 55)
  } else {
    None
  }
}

fn decode_hex(text : String) -> Bytes? {
  let chars = text.to_array()
  if chars.length() % 2 != 0 { return None }
  let out : Array[Byte] = []
  let mut i = 0
  while i < chars.length() {
    let high = nibble(chars[i])
    let low = nibble(chars[i + 1])
    match (high, low) {
      (Some(high), Some(low)) => out.push(((high << 4) | low).to_byte())
      _ => return None
    }
    i += 2
  }
  Some(Bytes::from_array(out[:]))
}

fn hex(data : Bytes) -> String {
  let digits = "0123456789abcdef".to_array()
  let out = StringBuilder::StringBuilder()
  for byte in data.iter() {
    let value = byte.to_int()
    out.write_char(digits[(value >> 4) & 0x0F])
    out.write_char(digits[value & 0x0F])
  }
  out.to_string()
}

fn frame_type_name(kind : @h2.FrameType) -> String {
  match kind {
    @h2.FrameType::Data => "DATA"
    @h2.FrameType::Headers => "HEADERS"
    @h2.FrameType::Priority => "PRIORITY"
    @h2.FrameType::RstStream => "RST_STREAM"
    @h2.FrameType::Settings => "SETTINGS"
    @h2.FrameType::PushPromise => "PUSH_PROMISE"
    @h2.FrameType::Ping => "PING"
    @h2.FrameType::GoAway => "GOAWAY"
    @h2.FrameType::WindowUpdate => "WINDOW_UPDATE"
    @h2.FrameType::Continuation => "CONTINUATION"
    @h2.FrameType::Unknown(value) => "UNKNOWN_" + value.to_string()
  }
}

fn stream_state_name(state : @h2.StreamState) -> String {
  match state {
    @h2.StreamState::Idle => "idle"
    @h2.StreamState::Open => "open"
    @h2.StreamState::HalfClosedLocal => "half-closed-local"
    @h2.StreamState::HalfClosedRemote => "half-closed-remote"
    @h2.StreamState::ReservedLocal => "reserved-local"
    @h2.StreamState::ReservedRemote => "reserved-remote"
    @h2.StreamState::Closed => "closed"
  }
}

fn headers_json(headers : Array[@h1.Header]) -> Json {
  let values = headers.map(fn(header) {
    let fields : Map[String, Json] = Map([])
    fields["name"] = Json::string(header.name)
    fields["value"] = Json::string(header.value)
    Json::object(fields)
  })
  Json::array(values)
}

fn settings_json(settings : Array[(Int, UInt32)]) -> Json {
  Json::array(settings.map(fn(pair) {
    Json::array([@json.to_json(pair.0), @json.to_json(pair.1)])
  }))
}

fn issue_json(domain : String, code : String, message : String, offset : Int) -> Json {
  let fields : Map[String, Json] = Map([])
  fields["domain"] = Json::string(domain)
  fields["code"] = Json::string(code)
  fields["message"] = Json::string(message)
  fields["offset"] = @json.to_json(offset)
  Json::object(fields)
}

fn envelope(kind : String, input_hex : String, result : Json, error : Json, ok : Bool) -> String {
  let fields : Map[String, Json] = Map([])
  fields["protocol"] = Json::string("moonhttp-web-v2")
  fields["kind"] = Json::string(kind)
  fields["ok"] = Json::boolean(ok)
  fields["input_hex"] = Json::string(input_hex)
  fields["result"] = result
  fields["error"] = error
  Json::object(fields).stringify(indent=2)
}

fn h1_issue_json(issue : @h1.H1Issue) -> Json {
  issue_json("h1", issue.code, issue.message, issue.offset)
}

fn h1_result_json(report : @h1.H1Diagnostic) -> Json {
  let start_line : Map[String, Json] = Map([])
  if report.message_type == "request" {
    start_line["method"] = Json::string(report.verb)
    start_line["target"] = Json::string(report.target)
    start_line["version"] = Json::string(report.version)
  } else {
    start_line["version"] = Json::string(report.version)
    start_line["status"] = @json.to_json(report.status)
    start_line["reason"] = Json::string(report.reason)
  }
  let body : Map[String, Json] = Map([])
  body["length"] = @json.to_json(report.body.length)
  body["preview"] = Json::string(report.body.preview)
  body["preview_hex"] = Json::string(report.body.preview_hex)
  let fields : Map[String, Json] = Map([])
  fields["message_type"] = Json::string(report.message_type)
  fields["start_line"] = Json::object(start_line)
  fields["start_line_text"] = Json::string(report.start_line)
  fields["headers"] = headers_json(report.headers)
  fields["framing"] = Json::string(report.body.framing)
  fields["body"] = Json::object(body)
  fields["chunks"] = Json::array(report.chunks.map(fn(chunk) {
    let chunk_fields : Map[String, Json] = Map([])
    chunk_fields["size"] = @json.to_json(chunk.size)
    chunk_fields["preview"] = Json::string(chunk.preview)
    chunk_fields["preview_hex"] = Json::string(chunk.preview_hex)
    Json::object(chunk_fields)
  }))
  fields["trailers"] = headers_json(report.trailers)
  fields["consumed"] = @json.to_json(report.consumed)
  fields["remaining"] = @json.to_json(report.remaining)
  Json::object(fields)
}

fn stream_snapshot_json(stream : @h2.StreamSnapshot) -> Json {
  let fields : Map[String, Json] = Map([])
  fields["id"] = @json.to_json(stream.id)
  fields["state"] = Json::string(stream_state_name(stream.state))
  fields["send_window"] = @json.to_json(stream.send_window.to_int())
  fields["recv_window"] = @json.to_json(stream.recv_window.to_int())
  Json::object(fields)
}

fn connection_snapshot_json(snapshot : @h2.ConnectionSnapshot) -> Json {
  let fields : Map[String, Json] = Map([])
  fields["state"] = Json::string(snapshot.state)
  fields["send_window"] = @json.to_json(snapshot.send_window.to_int())
  fields["recv_window"] = @json.to_json(snapshot.recv_window.to_int())
  fields["initial_window_size"] = @json.to_json(snapshot.initial_window_size.to_int())
  fields["peer_max_frame_size"] = @json.to_json(snapshot.peer_max_frame_size)
  fields["next_stream_id"] = @json.to_json(snapshot.next_stream_id)
  fields["continuation_stream"] = match snapshot.continuation_stream {
    Some(value) => @json.to_json(value)
    None => Json::null()
  }
  fields["streams"] = Json::array(snapshot.streams.map(fn(stream) { stream_snapshot_json(stream) }))
  Json::object(fields)
}

fn h2_event_json(event : @h2.Event) -> Json {
  let fields : Map[String, Json] = Map([])
  match event {
    @h2.Event::Headers(stream_id, headers) => {
      fields["kind"] = Json::string("headers")
      fields["stream_id"] = @json.to_json(stream_id)
      fields["headers"] = headers_json(headers)
      fields["detail"] = Json::string(headers.map(fn(header) { header.name + "=" + header.value }).join("; "))
    }
    @h2.Event::Data(stream_id, data) => {
      let end = data.length().min(64)
      let preview = @utf8.decode_lossy(data.get_view(start=0, end=end).unwrap().to_owned())
      fields["kind"] = Json::string("data")
      fields["stream_id"] = @json.to_json(stream_id)
      fields["length"] = @json.to_json(data.length())
      fields["preview"] = Json::string(preview)
      fields["detail"] = Json::string(data.length().to_string() + " bytes")
    }
    @h2.Event::Reset(stream_id, code) => {
      fields["kind"] = Json::string("reset")
      fields["stream_id"] = @json.to_json(stream_id)
      fields["code"] = @json.to_json(code)
      fields["detail"] = Json::string("stream " + stream_id.to_string() + " reset " + code.to_string())
    }
    @h2.Event::GoAway(last, code, debug) => {
      fields["kind"] = Json::string("goaway")
      fields["last_stream_id"] = @json.to_json(last)
      fields["error_code"] = @json.to_json(code)
      fields["debug_preview"] = Json::string(@utf8.decode_lossy(debug))
      fields["detail"] = Json::string("last=" + last.to_string() + " code=" + code.to_string())
    }
    @h2.Event::Settings(settings) => {
      fields["kind"] = Json::string("settings")
      fields["settings"] = settings_json(settings)
      fields["detail"] = Json::string(settings.length().to_string() + " settings")
    }
    @h2.Event::WindowUpdate(stream_id, increment) => {
      fields["kind"] = Json::string("window_update")
      fields["stream_id"] = @json.to_json(stream_id)
      fields["increment"] = @json.to_json(increment)
      fields["detail"] = Json::string("stream " + stream_id.to_string() + " +" + increment.to_string())
    }
    @h2.Event::PushPromise(stream_id, promised_id, headers) => {
      fields["kind"] = Json::string("push_promise")
      fields["stream_id"] = @json.to_json(stream_id)
      fields["promised_stream_id"] = @json.to_json(promised_id)
      fields["headers"] = headers_json(headers)
      fields["detail"] = Json::string("stream " + stream_id.to_string() + " promises " + promised_id.to_string())
    }
  }
  Json::object(fields)
}

fn h2_frame_json(frame : @h2.FrameSnapshot) -> Json {
  let fields : Map[String, Json] = Map([])
  fields["index"] = @json.to_json(frame.index)
  fields["offset"] = @json.to_json(frame.offset)
  fields["type"] = Json::string(frame_type_name(frame.kind))
  fields["flags"] = @json.to_json(frame.flags)
  fields["stream_id"] = @json.to_json(frame.stream_id)
  fields["length"] = @json.to_json(frame.length)
  fields["payload_preview"] = Json::string(frame.payload_preview)
  fields["payload_hex"] = Json::string(hex(frame.payload))
  Json::object(fields)
}

fn h2_trace_json(trace : @h2.FrameTrace) -> Json {
  let fields : Map[String, Json] = Map([])
  fields["index"] = @json.to_json(trace.index)
  fields["offset"] = @json.to_json(trace.offset)
  fields["type"] = Json::string(frame_type_name(trace.frame.kind))
  fields["stream_id"] = @json.to_json(trace.frame.stream_id)
  fields["events"] = Json::array(trace.events.map(fn(event) { h2_event_json(event) }))
  fields["settings"] = settings_json(trace.settings)
  fields["before"] = connection_snapshot_json(trace.before)
  fields["after"] = connection_snapshot_json(trace.after)
  Json::object(fields)
}

fn h2_result_json(report : @h2.H2Diagnostic) -> Json {
  let all_settings : Array[(Int, UInt32)] = []
  for trace in report.trace {
    for setting in trace.settings { all_settings.push(setting) }
  }
  let fields : Map[String, Json] = Map([])
  fields["frame_count"] = @json.to_json(report.frames.length())
  fields["frames"] = Json::array(report.frames.map(fn(frame) { h2_frame_json(frame) }))
  fields["trace"] = Json::array(report.trace.map(fn(trace) { h2_trace_json(trace) }))
  fields["settings"] = settings_json(all_settings)
  fields["connection"] = connection_snapshot_json(report.connection)
  fields["streams"] = Json::array(report.connection.streams.map(fn(stream) { stream_snapshot_json(stream) }))
  Json::object(fields)
}

fn hpack_table_json(entry : @hpack.HpackTableEntry) -> Json {
  let fields : Map[String, Json] = Map([])
  fields["index"] = @json.to_json(entry.index)
  fields["name"] = Json::string(entry.name)
  fields["value"] = Json::string(entry.value)
  fields["size"] = @json.to_json(entry.size)
  Json::object(fields)
}

fn hpack_event_json(event : @hpack.HpackEvent) -> Json {
  let fields : Map[String, Json] = Map([])
  fields["index"] = @json.to_json(event.index)
  fields["kind"] = Json::string(event.kind)
  fields["table"] = Json::string(event.table)
  fields["table_index"] = @json.to_json(event.table_index)
  fields["name"] = Json::string(event.name)
  fields["value"] = Json::string(event.value)
  fields["name_huffman"] = Json::boolean(event.name_huffman)
  fields["value_huffman"] = Json::boolean(event.value_huffman)
  fields["indexed_name"] = Json::boolean(event.indexed_name)
  fields["incremental"] = Json::boolean(event.incremental)
  fields["table_action"] = Json::string(event.table_action)
  Json::object(fields)
}

fn hpack_result_json(report : @hpack.HpackDiagnostic) -> Json {
  let fields : Map[String, Json] = Map([])
  fields["operation"] = Json::string(report.operation)
  fields["headers"] = headers_json(report.headers)
  fields["encoded_hex"] = Json::string(hex(report.encoded))
  fields["table_size"] = @json.to_json(report.table_size)
  fields["dynamic_size"] = @json.to_json(report.dynamic_size)
  fields["dynamic_before"] = Json::array(report.dynamic_before.map(fn(entry) { hpack_table_json(entry) }))
  fields["dynamic_after"] = Json::array(report.dynamic_after.map(fn(entry) { hpack_table_json(entry) }))
  fields["events"] = Json::array(report.events.map(fn(event) { hpack_event_json(event) }))
  Json::object(fields)
}

fn h1_json(data : Bytes) -> String raise @h1.HttpError {
  let (request, consumed) = @h1.parse_request(data)
  let fields : Map[String, Json] = Map([])
  fields["method"] = Json::string(request.verb)
  fields["target"] = Json::string(request.target)
  fields["version"] = Json::string(request.version)
  fields["body_hex"] = Json::string(hex(request.body))
  fields["consumed"] = @json.to_json(consumed)
  Json::object(fields).stringify(indent=2)
}

fn h2_json(data : Bytes) -> String raise @h2.H2Error {
  let frames : Array[Json] = []
  let mut offset = 0
  while offset < data.length() {
    let remaining = data.get_view(start=offset, end=data.length()).unwrap().to_owned()
    let (frame, consumed) = @h2.parse_frame(remaining)
    let fields : Map[String, Json] = Map([])
    fields["type"] = Json::string(frame_type_name(frame.kind))
    fields["flags"] = @json.to_json(frame.flags)
    fields["stream_id"] = @json.to_json(frame.stream_id)
    fields["length"] = @json.to_json(frame.payload.length())
    fields["payload_hex"] = Json::string(hex(frame.payload))
    frames.push(Json::object(fields))
    offset += consumed
  }
  Json::array(frames).stringify(indent=2)
}

fn xray_h1(input_hex : String, data : Bytes) -> String {
  let report = @h1.inspect(data)
  let error = match report.issue {
    Some(issue) => h1_issue_json(issue)
    None => Json::null()
  }
  envelope("h1", input_hex, h1_result_json(report), error, report.issue is None)
}

fn xray_h2(input_hex : String, data : Bytes) -> String {
  let connection = @h2.Connection::new(false)
  let report = connection.trace_frames(data)
  let error = match report.issue {
    Some(issue) => issue_json("h2", issue.code, issue.message, issue.offset)
    None => Json::null()
  }
  envelope("h2", input_hex, h2_result_json(report), error, report.issue is None)
}

fn xray_hpack(input_hex : String, data : Bytes) -> String {
  let decoder = @hpack.Decoder::new(4096)
  let report = @hpack.decode_diagnostic(decoder, data)
  let error = match report.issue {
    Some(issue) => issue_json("hpack", issue.code, issue.message, issue.offset)
    None => Json::null()
  }
  envelope("hpack", input_hex, hpack_result_json(report), error, report.issue is None)
}

fn xray_hpack_encode(items : Array[String]) -> String {
  let headers : Array[@h1.Header] = []
  for item in items {
    match item.split_once("=") {
      Some((name, value)) => headers.push({ name: name.to_owned(), value: value.to_owned() })
      None => return envelope("hpack", "", Json::null(), issue_json("input", "InvalidHeader", "header must be NAME=VALUE", 0), false)
    }
  }
  let encoder = @hpack.Encoder::new(4096)
  let report = @hpack.encode_diagnostic(encoder, headers)
  envelope("hpack", "", hpack_result_json(report), Json::null(), true)
}

fn main {
  let args = @env.args()
  if args.length() >= 2 && args[1] == "xray" {
    if args.length() < 4 {
      println(error_json("usage: moonhttp-web xray h1|h2|hpack HEX | xray hpack-encode NAME=VALUE..."))
      return
    }
    if args[2] == "hpack-encode" {
      println(xray_hpack_encode(args[3:].to_owned()))
      return
    }
    if !(args[2] == "h1" || args[2] == "h2" || args[2] == "hpack") {
      println(envelope(args[2], args[3], Json::null(), issue_json("input", "UnknownProtocol", "unknown xray protocol", 0), false))
      return
    }
    let data = match decode_hex(args[3]) {
      Some(data) => data
      None => {
        println(envelope(args[2], args[3], Json::null(), issue_json("input", "InvalidHex", "invalid hex input", 0), false))
        return
      }
    }
    let result = if args[2] == "h1" {
      xray_h1(args[3], data)
    } else if args[2] == "h2" {
      xray_h2(args[3], data)
    } else {
      xray_hpack(args[3], data)
    }
    println(result)
    return
  }
  if args.length() < 3 || !(args[1] == "h1" || args[1] == "h2") {
    println(error_json("usage: moonhttp-web h1|h2 HEX | xray h1|h2|hpack HEX"))
    return
  }
  let data = match decode_hex(args[2]) {
    Some(data) => data
    None => { println(error_json("invalid hex input")); return }
  }
  let result = if args[1] == "h1" {
    h1_json(data) catch { error => error_json(error.to_string()) }
  } else {
    h2_json(data) catch { error => error_json(error.to_string()) }
  }
  println(result)
}
