pub(all) struct Header {
  name : String
  value : String
} derive(Eq, Debug)

pub(all) struct Request {
  verb : String
  target : String
  version : String
  headers : Array[Header]
  body : Bytes
} derive(Eq, Debug)

pub(all) struct Response {
  status : Int
  reason : String
  version : String
  headers : Array[Header]
  body : Bytes
} derive(Eq, Debug)

pub(all) suberror HttpError {
  InvalidLine
  InvalidHeader
  InvalidLength
  InvalidChunk
  Truncated
  ConflictingFraming
} derive(Eq, Debug)

pub impl Show for HttpError with fn output(self : HttpError, logger : &Logger) -> Unit {
  match self {
    InvalidLine => logger.write_string("invalid HTTP start line")
    InvalidHeader => logger.write_string("invalid HTTP header")
    InvalidLength => logger.write_string("invalid Content-Length")
    InvalidChunk => logger.write_string("invalid chunked body")
    Truncated => logger.write_string("truncated HTTP message")
    ConflictingFraming => logger.write_string("conflicting HTTP body framing")
  }
}

fn find_crlf(data : Bytes, start : Int) -> Int raise HttpError {
  let mut i = start
  while i + 1 < data.length() {
    if data[i] == 13 && data[i + 1] == 10 { return i }
    i += 1
  }
  raise HttpError::Truncated
}

fn line_text(data : Bytes, start : Int, end : Int) -> String raise HttpError {
  @utf8.decode(data.get_view(start=start, end=end).unwrap()) catch { _ => raise HttpError::InvalidLine }
}

fn header_name_valid(name : String) -> Bool {
  let chars = name.to_array()
  if chars.length() == 0 { return false }
  for c in chars {
    let value = c.to_int()
    if !((value >= 65 && value <= 90) || (value >= 97 && value <= 122) || (value >= 48 && value <= 57) || "!#$%&'*+-.^_`|~".to_array().contains(c)) {
      return false
    }
  }
  true
}

fn parse_headers(data : Bytes, start : Int) -> (Array[Header], Int) raise HttpError {
  let headers : Array[Header] = []
  let mut pos = start
  while true {
    let end = find_crlf(data, pos)
    if end - pos > 8192 { raise HttpError::InvalidHeader }
    if end == pos { return (headers, pos + 2) }
    if headers.length() >= 100 { raise HttpError::InvalidHeader }
    let line = line_text(data, pos, end)
    match line.split_once(":") {
      Some((name_view, value_view)) => {
        let name = name_view.to_owned()
        if !header_name_valid(name) { raise HttpError::InvalidHeader }
        headers.push({ name, value: value_view.trim().to_owned() })
      }
      None => raise HttpError::InvalidHeader
    }
    pos = end + 2
  }
  raise HttpError::Truncated
}

fn get_header(headers : Array[Header], name : String) -> String? {
  for header in headers {
    if header.name.to_lower() == name.to_lower() { return Some(header.value) }
  }
  None
}

fn content_length(headers : Array[Header]) -> Int raise HttpError {
  let mut found : Int? = None
  for header in headers {
    if header.name.to_lower() == "content-length" {
      let value = @string.parse_int(header.value) catch { _ => raise HttpError::InvalidLength }
      if value < 0 { raise HttpError::InvalidLength }
      match found {
        Some(previous) if previous != value => raise HttpError::ConflictingFraming
        Some(_) => ()
        None => found = Some(value)
      }
    }
  }
  match found { Some(value) => value; None => 0 }
}

fn decode_chunked(data : Bytes, start : Int) -> (Bytes, Int) raise HttpError {
  let mut pos = start
  let output : Array[Byte] = []
  while true {
    let line_end = find_crlf(data, pos)
    if line_end - pos > 8192 { raise HttpError::InvalidChunk }
    let line = line_text(data, pos, line_end)
    let size_text = match line.split_once(";") { Some((value, _)) => value.to_owned(); None => line }
    let size = @string.parse_int(size_text, base=16) catch { _ => raise HttpError::InvalidChunk }
    if size < 0 { raise HttpError::InvalidChunk }
    pos = line_end + 2
    if size == 0 {
      while true {
        let trailer_end = find_crlf(data, pos)
        if trailer_end == pos { return (Bytes::from_array(output[:]), pos + 2) }
        if trailer_end - pos > 8192 { raise HttpError::InvalidChunk }
        let trailer = line_text(data, pos, trailer_end)
        match trailer.split_once(":") {
          Some((name, _)) => {
            if !header_name_valid(name.to_owned()) { raise HttpError::InvalidChunk }
          }
          None => raise HttpError::InvalidChunk
        }
        pos = trailer_end + 2
      }
    }
    if pos + size + 2 > data.length() { raise HttpError::Truncated }
    for i in 0..<size { output.push(data[pos + i]) }
    pos += size
    if data[pos] != 13 || data[pos + 1] != 10 { raise HttpError::InvalidChunk }
    pos += 2
  }
  raise HttpError::Truncated
}

fn body_length(data : Bytes, headers : Array[Header], start : Int) -> (Bytes, Int) raise HttpError {
  let transfer = get_header(headers, "transfer-encoding")
  let length = content_length(headers)
  if transfer is Some(_) && get_header(headers, "content-length") is Some(_) {
    raise HttpError::ConflictingFraming
  }
  match transfer {
    Some(value) if value.to_lower().contains("chunked") => decode_chunked(data, start)
    Some(_) => raise HttpError::InvalidHeader
    None => {
      if start + length > data.length() { raise HttpError::Truncated }
      (data.get_view(start=start, end=start + length).unwrap().to_owned(), start + length)
    }
  }
}

pub fn parse_request(data : Bytes) -> (Request, Int) raise HttpError {
  let line_end = find_crlf(data, 0)
  if line_end > 8192 { raise HttpError::InvalidLine }
  let line = line_text(data, 0, line_end)
  let parts = line.split(" ").to_array()
  if parts.length() != 3 || !header_name_valid(parts[0].to_owned()) || parts[1] == "" {
    raise HttpError::InvalidLine
  }
  if parts[2] != "HTTP/1.1" && parts[2] != "HTTP/1.0" { raise HttpError::InvalidLine }
  let (headers, body_start) = parse_headers(data, line_end + 2)
  let (body, consumed) = body_length(data, headers, body_start)
  ({ verb: parts[0].to_owned(), target: parts[1].to_owned(), version: parts[2].to_owned(), headers, body }, consumed)
}

pub fn parse_response(data : Bytes) -> (Response, Int) raise HttpError {
  let line_end = find_crlf(data, 0)
  if line_end > 8192 { raise HttpError::InvalidLine }
  let line = line_text(data, 0, line_end)
  let parts = line.split(" ").to_array()
  if parts.length() < 2 { raise HttpError::InvalidLine }
  if parts[0] != "HTTP/1.1" && parts[0] != "HTTP/1.0" { raise HttpError::InvalidLine }
  let status = @string.parse_int(parts[1]) catch { _ => raise HttpError::InvalidLine }
  if status < 100 || status > 599 { raise HttpError::InvalidLine }
  let reason = if parts.length() >= 3 { parts[2:].join(" ") } else { "" }
  let (headers, body_start) = parse_headers(data, line_end + 2)
  let (body, consumed) = body_length(data, headers, body_start)
  ({ status, reason, version: parts[0].to_owned(), headers, body }, consumed)
}

pub fn encode_request(request : Request) -> Bytes {
  let out = StringBuilder::StringBuilder()
  out.write_string(request.verb + " " + request.target + " " + request.version + "\r\n")
  for header in request.headers {
    out.write_string(header.name + ": " + header.value + "\r\n")
  }
  out.write_string("\r\n")
  let bytes = @utf8.encode(out.to_string()).to_array()
  for byte in request.body.iter() { bytes.push(byte) }
  Bytes::from_array(bytes[:])
}

pub fn encode_response(response : Response) -> Bytes {
  let out = StringBuilder::StringBuilder()
  out.write_string(response.version + " " + response.status.to_string() + " " + response.reason + "\r\n")
  for header in response.headers {
    out.write_string(header.name + ": " + header.value + "\r\n")
  }
  out.write_string("\r\n")
  let bytes = @utf8.encode(out.to_string()).to_array()
  for byte in response.body.iter() { bytes.push(byte) }
  Bytes::from_array(bytes[:])
}

pub extend Header with Eq::{equal, not_equal}
pub extend Header with @debug.Debug::{to_repr}
pub extend Request with Eq::{equal, not_equal}
pub extend Request with @debug.Debug::{to_repr}
pub extend Response with Eq::{equal, not_equal}
pub extend Response with @debug.Debug::{to_repr}
pub extend HttpError with Eq::{equal, not_equal}
pub extend HttpError with @debug.Debug::{to_repr}
pub extend HttpError with Show::{to_string, output}
