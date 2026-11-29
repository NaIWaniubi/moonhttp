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

fn main {
  let args = @env.args()
  if args.length() < 3 || (args[1] != "h1" && args[1] != "h2") {
    println(error_json("usage: moonhttp-web h1|h2 HEX"))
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
