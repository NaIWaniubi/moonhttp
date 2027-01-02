fn fail(message : String) -> Unit {
  let fields : Map[String, Json] = Map([])
  fields["error"] = Json::string(message)
  println(Json::object(fields).stringify())
  @sys.exit(2)
}

fn option(args : Array[String], name : String) -> String? {
  for i in 0..<args.length() {
    if args[i] == name && i + 1 < args.length() { return Some(args[i + 1]) }
  }
  None
}

fn hex(data : Bytes) -> String {
  let out = StringBuilder::StringBuilder()
  let digits = "0123456789abcdef".to_array()
  for byte in data.iter() {
    let value = byte.to_int()
    out.write_char(digits[(value >> 4) & 0x0F])
    out.write_char(digits[value & 0x0F])
  }
  out.to_string()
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
    match (nibble(chars[i]), nibble(chars[i + 1])) {
      (Some(high), Some(low)) => out.push(((high << 4) | low).to_byte())
      _ => return None
    }
    i += 2
  }
  Some(Bytes::from_array(out[:]))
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

fn command_h1(args : Array[String]) -> Unit {
  if args.length() < 3 { fail("usage: moonhttp h1-parse FILE [--response]"); return }
  let data = @fs.read_file_to_bytes(args[2]) catch { _ => { fail("cannot read input file"); return } }
  let response_mode = args.contains("--response")
  if response_mode {
    let (response, consumed) = @h1.parse_response(data) catch { error => { fail(error.to_string()); return } }
    let fields : Map[String, Json] = Map([])
    fields["version"] = Json::string(response.version)
    fields["status"] = @json.to_json(response.status)
    fields["reason"] = Json::string(response.reason)
    fields["headers"] = headers_json(response.headers)
    fields["body_hex"] = Json::string(hex(response.body))
    fields["consumed"] = @json.to_json(consumed)
    println(Json::object(fields).stringify(indent=2))
  } else {
    let (request, consumed) = @h1.parse_request(data) catch { error => { fail(error.to_string()); return } }
    let fields : Map[String, Json] = Map([])
    fields["method"] = Json::string(request.verb)
    fields["target"] = Json::string(request.target)
    fields["version"] = Json::string(request.version)
    fields["headers"] = headers_json(request.headers)
    fields["body_hex"] = Json::string(hex(request.body))
    fields["consumed"] = @json.to_json(consumed)
    println(Json::object(fields).stringify(indent=2))
  }
}

fn command_h1_pipeline(args : Array[String]) -> Unit {
  if args.length() < 3 { fail("usage: moonhttp h1-pipeline FILE [--response]"); return }
  let data = @fs.read_file_to_bytes(args[2]) catch { _ => { fail("cannot read input file"); return } }
  let messages : Array[Json] = []
  if args.contains("--response") {
    let responses = @h1.parse_response_pipeline(data) catch { error => { fail(error.to_string()); return } }
    for response in responses {
      let fields : Map[String, Json] = Map([])
      fields["version"] = Json::string(response.version)
      fields["status"] = @json.to_json(response.status)
      fields["reason"] = Json::string(response.reason)
      fields["headers"] = headers_json(response.headers)
      fields["body_hex"] = Json::string(hex(response.body))
      fields["body_length"] = @json.to_json(response.body.length())
      fields["keep_alive"] = Json::boolean(@h1.keep_alive(response.version, response.headers))
      messages.push(Json::object(fields))
    }
  } else {
    let requests = @h1.parse_request_pipeline(data) catch { error => { fail(error.to_string()); return } }
    for request in requests {
      let fields : Map[String, Json] = Map([])
      fields["method"] = Json::string(request.verb)
      fields["target"] = Json::string(request.target)
      fields["version"] = Json::string(request.version)
      fields["headers"] = headers_json(request.headers)
      fields["body_hex"] = Json::string(hex(request.body))
      fields["body_length"] = @json.to_json(request.body.length())
      fields["keep_alive"] = Json::boolean(@h1.keep_alive(request.version, request.headers))
      messages.push(Json::object(fields))
    }
  }
  let fields : Map[String, Json] = Map([])
  fields["messages"] = Json::array(messages)
  fields["count"] = @json.to_json(messages.length())
  println(Json::object(fields).stringify(indent=2))
}


fn command_h2_exchange(args : Array[String]) -> Unit {
  let path = if args.length() >= 3 { args[2] } else { "/hello" }
  let payload_text = if args.length() >= 4 { args[3] } else { "hello moonbit" }
  let client = @h2.Connection::new(true)
  let request_headers : Array[@h1.Header] = [
    { name: ":method", value: "GET" },
    { name: ":scheme", value: "https" },
    { name: ":authority", value: "example.com" },
    { name: ":path", value: path },
  ]
  let empty_body : Bytes = b""
  let (stream_id, request_frames) = client.send_request(request_headers, empty_body) catch { error => { fail(error.to_string()); return } }
  let server = @h2.Connection::new(false)
  let server_events : Array[String] = []
  for frame in request_frames {
    let events = server.handle_frame(frame) catch { error => { fail(error.to_string()); return } }
    for event in events {
      match event {
        @h2.Event::Headers(id, headers) => server_events.push("headers:" + id.to_string() + ":" + headers.length().to_string())
        @h2.Event::Data(id, data) => server_events.push("data:" + id.to_string() + ":" + data.length().to_string())
        _ => ()
      }
    }
  }
  let response_headers : Array[@h1.Header] = [
    { name: ":status", value: "200" },
    { name: "content-type", value: "text/plain" },
  ]
  let response_frames = server.send_response(stream_id, response_headers, @utf8.encode(payload_text)) catch { error => { fail(error.to_string()); return } }
  let client_events : Array[String] = []
  let response_body = StringBuilder::StringBuilder()
  for frame in response_frames {
    let events = client.handle_frame(frame) catch { error => { fail(error.to_string()); return } }
    for event in events {
      match event {
        @h2.Event::Headers(id, headers) => client_events.push("headers:" + id.to_string() + ":" + headers.length().to_string())
        @h2.Event::Data(id, data) => {
          client_events.push("data:" + id.to_string() + ":" + data.length().to_string())
          response_body.write_string(@utf8.decode_lossy(data))
        }
        _ => ()
      }
    }
  }
  let snapshot = client.snapshot()
  let stream_state = if snapshot.streams.length() > 0 {
    match snapshot.streams[0].state {
      @h2.StreamState::Open => "open"
      @h2.StreamState::HalfClosedLocal => "half-closed-local"
      @h2.StreamState::HalfClosedRemote => "half-closed-remote"
      @h2.StreamState::ReservedLocal => "reserved-local"
      @h2.StreamState::ReservedRemote => "reserved-remote"
      @h2.StreamState::Closed => "closed"
      @h2.StreamState::Idle => "idle"
    }
  } else {
    "none"
  }
  let out : Map[String, Json] = Map([])
  out["stream_id"] = @json.to_json(stream_id)
  out["request_frames"] = @json.to_json(request_frames.length())
  out["response_frames"] = @json.to_json(response_frames.length())
  out["server_events"] = Json::array(server_events.map(Json::string))
  out["client_events"] = Json::array(client_events.map(Json::string))
  out["body"] = Json::string(response_body.to_string())
  out["stream_state"] = Json::string(stream_state)
  println(Json::object(out).stringify(indent=2))
}

fn command_h2_push(args : Array[String]) -> Unit {
  let path = if args.length() >= 3 { args[2] } else { "/asset.js" }
  let server = @h2.Connection::new(false)
  let encoder = @hpack.Encoder::new(4096)
  let request_block = @hpack.encode(encoder, [
    { name: ":method", value: "GET" },
    { name: ":scheme", value: "https" },
    { name: ":authority", value: "example.com" },
    { name: ":path", value: "/" },
  ])
  let request_frame : @h2.Frame = {
    kind: @h2.FrameType::Headers,
    flags: 0x05,
    stream_id: 1,
    payload: request_block,
  }
  let request_events = server.handle_frame(request_frame) catch { error => { fail(error.to_string()); return } }
  let promised_headers : Array[@h1.Header] = [
    { name: ":method", value: "GET" },
    { name: ":scheme", value: "https" },
    { name: ":authority", value: "example.com" },
    { name: ":path", value: path },
  ]
  let push_frames = server.push_promise(1, promised_headers) catch { error => { fail(error.to_string()); return } }
  let client = @h2.Connection::new(true)
  let _ = client.open_stream(([] : Array[@h1.Header])) catch { error => { fail(error.to_string()); return } }
  let client_events : Array[Json] = []
  let frame_descriptions : Array[Json] = []
  for frame in push_frames {
    let bytes = @h2.encode_frame(frame)
    let fields : Map[String, Json] = Map([])
    fields["type"] = Json::string(frame_type_name(frame.kind))
    fields["flags"] = @json.to_json(frame.flags)
    fields["stream_id"] = @json.to_json(frame.stream_id)
    fields["hex"] = Json::string(hex(bytes))
    frame_descriptions.push(Json::object(fields))
    let (decoded, _) = @h2.parse_frame(bytes) catch { error => { fail(error.to_string()); return } }
    let events = client.handle_frame(decoded) catch { error => { fail(error.to_string()); return } }
    for event in events {
      match event {
        @h2.Event::PushPromise(stream_id, promised_id, headers) => {
          let ef : Map[String, Json] = Map([])
          ef["kind"] = Json::string("push_promise")
          ef["stream_id"] = @json.to_json(stream_id)
          ef["promised_stream_id"] = @json.to_json(promised_id)
          ef["headers"] = headers_json(headers)
          client_events.push(Json::object(ef))
        }
        _ => ()
      }
    }
  }
  let snapshot = client.snapshot()
  let streams_json : Array[Json] = []
  for stream in snapshot.streams {
    let sf : Map[String, Json] = Map([])
    sf["id"] = @json.to_json(stream.id)
    sf["state"] = Json::string(match stream.state {
      @h2.StreamState::ReservedRemote => "reserved-remote"
      @h2.StreamState::ReservedLocal => "reserved-local"
      @h2.StreamState::Open => "open"
      @h2.StreamState::HalfClosedLocal => "half-closed-local"
      @h2.StreamState::HalfClosedRemote => "half-closed-remote"
      @h2.StreamState::Closed => "closed"
      @h2.StreamState::Idle => "idle"
    })
    streams_json.push(Json::object(sf))
  }
  let out : Map[String, Json] = Map([])
  out["server_request_events"] = @json.to_json(request_events.length())
  out["frames"] = Json::array(frame_descriptions)
  out["client_events"] = Json::array(client_events)
  out["client_streams"] = Json::array(streams_json)
  println(Json::object(out).stringify(indent=2))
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

fn command_h2(args : Array[String]) -> Unit {
  if args.length() < 3 { fail("usage: moonhttp h2-frames FILE"); return }
  let data = @fs.read_file_to_bytes(args[2]) catch { _ => { fail("cannot read input file"); return } }
  let frames : Array[Json] = []
  let mut offset = 0
  while offset < data.length() {
    let remaining = data.get_view(start=offset, end=data.length()).unwrap().to_owned()
    let (frame, consumed) = @h2.parse_frame(remaining) catch { error => { fail(error.to_string()); return } }
    let fields : Map[String, Json] = Map([])
    fields["type"] = Json::string(frame_type_name(frame.kind))
    fields["flags"] = @json.to_json(frame.flags)
    fields["stream_id"] = @json.to_json(frame.stream_id)
    fields["length"] = @json.to_json(frame.payload.length())
    fields["payload_hex"] = Json::string(hex(frame.payload))
    frames.push(Json::object(fields))
    offset += consumed
  }
  println(Json::array(frames).stringify(indent=2))
}

fn command_hpack(args : Array[String]) -> Unit {
  if args[1] == "hpack-decode" {
    if args.length() != 3 { fail("usage: moonhttp hpack-decode HEX"); return }
    let data = match decode_hex(args[2]) {
      Some(data) => data
      None => { fail("invalid hex input"); return }
    }
    let decoder = @hpack.Decoder::new(4096)
    let headers = @hpack.decode(decoder, data) catch { error => { fail(error.to_string()); return } }
    println(headers_json(headers).stringify(indent=2))
  } else {
    if args.length() < 3 { fail("usage: moonhttp hpack-encode NAME=VALUE..."); return }
    let headers : Array[@h1.Header] = []
    for item in args[2:] {
      match item.split_once("=") {
        Some((name, value)) => headers.push({ name: name.to_owned(), value: value.to_owned() })
        None => { fail("header must be NAME=VALUE"); return }
      }
    }
    let encoder = @hpack.Encoder::new(4096)
    println(hex(@hpack.encode(encoder, headers)))
  }
}

fn positive_option(args : Array[String], name : String, default : Int) -> Int? {
  match option(args, name) {
    None => Some(default)
    Some(text) =>
      Some(@string.parse_int(text) catch { _ => 0 })
  }
}

fn command_bench(args : Array[String]) -> Unit {
  let streams = match positive_option(args, "--streams", 16) {
    Some(value) if value > 0 => value
    _ => { fail("--streams must be positive"); return }
  }
  let bytes = match positive_option(args, "--bytes", 65_536) {
    Some(value) if value > 0 => value
    _ => { fail("--bytes must be positive"); return }
  }
  let payload_array : Array[Byte] = []
  for i in 0..<bytes { payload_array.push((i % 251).to_byte()) }
  let payload = Bytes::from_array(payload_array[:])
  let connection = @h2.Connection::new(true)
  let clock = @bench.monotonic_clock_start()
  let mut frame_count = 0
  for _ in 0..<streams {
    let stream_id = connection.open_stream(([] : Array[@h1.Header])) catch { error => { fail(error.to_string()); return } }
    let mut sent = 0
    while sent < bytes {
      let remaining = bytes - sent
      let chunk_size = remaining.min(16_384)
      let chunk = payload.get_view(start=sent, end=sent + chunk_size).unwrap().to_owned()
      let end_stream = sent + chunk_size == bytes
      let frames = connection.send_data(stream_id, chunk, end_stream) catch { error => { fail(error.to_string()); return } }
      frame_count += frames.length()
      sent += chunk_size
      let increment = Bytes::from_array(b"\x00\x00\x40\x00".to_array())
      let stream_update : @h2.Frame = { kind: @h2.FrameType::WindowUpdate, flags: 0, stream_id, payload: increment }
      let connection_update : @h2.Frame = { kind: @h2.FrameType::WindowUpdate, flags: 0, stream_id: 0, payload: increment }
      let _ = connection.handle_frame(stream_update) catch { error => { fail(error.to_string()); return } }
      let _ = connection.handle_frame(connection_update) catch { error => { fail(error.to_string()); return } }
    }
  }
  let elapsed_us = @bench.monotonic_clock_end(clock)
  let fields : Map[String, Json] = Map([])
  fields["streams"] = @json.to_json(streams)
  fields["bytes_per_stream"] = @json.to_json(bytes)
  fields["frames"] = @json.to_json(frame_count)
  fields["elapsed_us"] = @json.to_json(elapsed_us)
  fields["frames_per_second"] = @json.to_json(if elapsed_us > 0.0 { frame_count.to_double() * 1_000_000.0 / elapsed_us } else { 0.0 })
  println(Json::object(fields).stringify(indent=2))
}

fn main {
  let args = @env.args()
  if args.length() < 2 {
    fail("usage: moonhttp h1-parse FILE [--response] | h1-pipeline FILE [--response] | h2-frames FILE | h2-push [PATH] | h2-exchange [PATH] [BODY] | hpack-encode NAME=VALUE... | hpack-decode HEX | bench [--streams N] [--bytes N]")
    return
  }
  match args[1] {
    "h1-parse" => command_h1(args)
    "h1-pipeline" => command_h1_pipeline(args)
    "h2-frames" => command_h2(args)
    "h2-push" => command_h2_push(args)
    "h2-exchange" => command_h2_exchange(args)
    "hpack-encode" | "hpack-decode" => command_hpack(args)
    "bench" => command_bench(args)
    "--help" | "-h" => println("moonhttp h1-parse|h1-pipeline|h2-frames|h2-push|h2-exchange|hpack-encode|hpack-decode|bench")
    _ => fail("unknown command: " + args[1])
  }
}
