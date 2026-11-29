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
    fail("usage: moonhttp h1-parse FILE [--response] | h2-frames FILE | hpack-encode NAME=VALUE... | hpack-decode HEX | bench [--streams N] [--bytes N]")
    return
  }
  match args[1] {
    "h1-parse" => command_h1(args)
    "h2-frames" => command_h2(args)
    "hpack-encode" | "hpack-decode" => command_hpack(args)
    "bench" => command_bench(args)
    "--help" | "-h" => println("moonhttp h1-parse|h2-frames|hpack-encode|hpack-decode|bench")
    _ => fail("unknown command: " + args[1])
  }
}
