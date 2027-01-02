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

pub(all) struct BodyDiagnostic {
  framing : String
  length : Int
  preview : String
  preview_hex : String
} derive(Eq, Debug)

pub(all) struct ChunkDiagnostic {
  size : Int
  preview : String
  preview_hex : String
} derive(Eq, Debug)

pub(all) struct H1Issue {
  code : String
  message : String
  offset : Int
} derive(Eq, Debug)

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

fn decimal_digits(value : String) -> Bool {
  let chars = value.to_array()
  if chars.length() == 0 { return false }
  for c in chars {
    if c < '0' || c > '9' { return false }
  }
  true
}

fn hex_digits(value : String) -> Bool {
  let chars = value.to_array()
  if chars.length() == 0 { return false }
  for c in chars {
    if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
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

fn get_combined_header(headers : Array[Header], name : String) -> String? {
  let out = StringBuilder::StringBuilder()
  let mut found = false
  for header in headers {
    if header.name.to_lower() == name.to_lower() {
      if found { out.write_char(',') }
      out.write_string(header.value)
      found = true
    }
  }
  if found { Some(out.to_string()) } else { None }
}

fn parse_transfer_codings(value : String) -> Array[String] raise HttpError {
  let parts : Array[String] = []
  let mut current = StringBuilder::StringBuilder()
  let mut in_quote = false
  let mut escaped = false
  for char in value.to_array() {
    if escaped {
      current.write_char(char)
      escaped = false
      continue
    }
    if in_quote && char == '\\' {
      current.write_char(char)
      escaped = true
      continue
    }
    if char == '"' {
      in_quote = !in_quote
      current.write_char(char)
      continue
    }
    if char == ',' && !in_quote {
      parts.push(current.to_string())
      current = StringBuilder::StringBuilder()
      continue
    }
    current.write_char(char)
  }
  if in_quote || escaped { raise HttpError::InvalidHeader }
  parts.push(current.to_string())

  let codings : Array[String] = []
  let mut chunked_count = 0
  for part in parts {
    let trimmed = part.trim().to_owned()
    let coding = match trimmed.split_once(";") {
      Some((token, _)) => token.trim().to_owned()
      None => trimmed
    }
    if coding.to_array().length() == 0 || !header_name_valid(coding) {
      raise HttpError::InvalidHeader
    }
    let normalized = coding.to_lower()
    if normalized == "chunked" { chunked_count += 1 }
    codings.push(normalized)
  }
  if codings.length() == 0 || chunked_count != 1 || codings[codings.length() - 1] != "chunked" {
    raise HttpError::InvalidHeader
  }
  codings
}

fn transfer_codings(headers : Array[Header]) -> Array[String] raise HttpError {
  match get_combined_header(headers, "transfer-encoding") {
    Some(value) => parse_transfer_codings(value)
    None => []
  }
}

fn has_header(headers : Array[Header], name : String) -> Bool {
  for header in headers {
    if header.name.to_lower() == name.to_lower() { return true }
  }
  false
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

fn preview(data : Bytes) -> (String, String) {
  let end = data.length().min(256)
  let bytes = data.get_view(start=0, end=end).unwrap().to_owned()
  (@utf8.decode_lossy(bytes), hex(bytes))
}

fn body_start_offset(data : Bytes) -> Int {
  let mut i = 0
  while i + 3 < data.length() {
    if data[i] == 13 && data[i + 1] == 10 && data[i + 2] == 13 && data[i + 3] == 10 {
      return i + 4
    }
    i += 1
  }
  data.length()
}

fn start_line_text(data : Bytes) -> String {
  let end = find_crlf(data, 0) catch { _ => data.length() }
  line_text(data, 0, end) catch { _ => @utf8.decode_lossy(data) }
}

fn header_value_offset(data : Bytes, target : String) -> Int {
  let mut pos = 0
  while pos < data.length() {
    let end = find_crlf(data, pos) catch { _ => return data.length() }
    if end == pos { return data.length() }
    let line = line_text(data, pos, end) catch { _ => return pos }
    match line.split_once(":") {
      Some((name, _)) => {
        if name.to_lower() == target.to_lower() {
          return pos + name.to_array().length() + 1
        }
      }
      None => return pos
    }
    pos = end + 2
  }
  data.length()
}

fn issue_code(error : HttpError) -> String {
  match error {
    InvalidLine => "InvalidLine"
    InvalidHeader => "InvalidHeader"
    InvalidLength => "InvalidLength"
    InvalidChunk => "InvalidChunk"
    Truncated => "Truncated"
    ConflictingFraming => "ConflictingFraming"
  }
}

fn locate_issue(data : Bytes, error : HttpError) -> Int {
  match error {
    InvalidLine => 0
    InvalidHeader => {
      let end = find_crlf(data, 0) catch { _ => return data.length() }
      end + 2
    }
    InvalidLength => header_value_offset(data, "content-length")
    InvalidChunk => body_start_offset(data)
    Truncated => data.length()
    ConflictingFraming => {
      let transfer = header_value_offset(data, "transfer-encoding")
      if transfer < data.length() { transfer } else { header_value_offset(data, "content-length") }
    }
  }
}

fn body_framing(headers : Array[Header]) -> String {
  let codings = transfer_codings(headers) catch { _ => return "unknown" }
  if codings.length() > 0 {
    return if codings[codings.length() - 1] == "chunked" { "chunked" } else { "unknown" }
  }
  if has_header(headers, "content-length") { return "content-length" }
  "none"
}

fn content_length(headers : Array[Header]) -> Int raise HttpError {
  let mut found : Int? = None
  for header in headers {
    if header.name.to_lower() == "content-length" {
      if !decimal_digits(header.value) { raise HttpError::InvalidLength }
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

fn decode_chunked_diagnostic(
  data : Bytes,
  start : Int,
) -> (Bytes, Int, Array[ChunkDiagnostic], Array[Header]) raise HttpError {
  let mut pos = start
  let output : Array[Byte] = []
  let chunks : Array[ChunkDiagnostic] = []
  let trailers : Array[Header] = []
  while true {
    let line_end = find_crlf(data, pos)
    if line_end - pos > 8192 { raise HttpError::InvalidChunk }
    let line = line_text(data, pos, line_end)
    let size_text = match line.split_once(";") { Some((value, _)) => value.trim().to_owned(); None => line }
    if !hex_digits(size_text) { raise HttpError::InvalidChunk }
    let size = @string.parse_int(size_text, base=16) catch { _ => raise HttpError::InvalidChunk }
    if size < 0 { raise HttpError::InvalidChunk }
    pos = line_end + 2
    if size == 0 {
      while true {
        let trailer_end = find_crlf(data, pos)
        if trailer_end == pos { return (Bytes::from_array(output[:]), pos + 2, chunks, trailers) }
        if trailer_end - pos > 8192 { raise HttpError::InvalidChunk }
        let trailer = line_text(data, pos, trailer_end)
        match trailer.split_once(":") {
          Some((name, value)) => {
            let owned_name = name.to_owned()
            if !header_name_valid(owned_name) { raise HttpError::InvalidChunk }
            trailers.push({ name: owned_name, value: value.trim().to_owned() })
          }
          None => raise HttpError::InvalidChunk
        }
        pos = trailer_end + 2
      }
    }
    if pos > data.length() - 2 || size > data.length() - pos - 2 { raise HttpError::Truncated }
    let chunk = data.get_view(start=pos, end=pos + size).unwrap().to_owned()
    let (chunk_preview, chunk_preview_hex) = preview(chunk)
    chunks.push({ size, preview: chunk_preview, preview_hex: chunk_preview_hex })
    for byte in chunk.iter() { output.push(byte) }
    pos += size
    if data[pos] != 13 || data[pos + 1] != 10 { raise HttpError::InvalidChunk }
    pos += 2
  }
  raise HttpError::Truncated
}

fn decode_chunked(data : Bytes, start : Int) -> (Bytes, Int) raise HttpError {
  let (body, consumed, _, _) = decode_chunked_diagnostic(data, start)
  (body, consumed)
}

fn body_length(data : Bytes, headers : Array[Header], start : Int) -> (Bytes, Int) raise HttpError {
  let transfer = get_combined_header(headers, "transfer-encoding")
  let length = content_length(headers)
  if transfer is Some(_) && get_header(headers, "content-length") is Some(_) {
    raise HttpError::ConflictingFraming
  }
  match transfer {
    Some(value) => {
      let _ = parse_transfer_codings(value)
      decode_chunked(data, start)
    }
    None => {
      if length > data.length() - start { raise HttpError::Truncated }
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
  let no_body = status == 204 || status == 304 || (status >= 100 && status < 200)
  let (body, consumed) = if no_body {
    (b"", body_start)
  } else {
    body_length(data, headers, body_start)
  }
  ({ status, reason, version: parts[0].to_owned(), headers, body }, consumed)
}

fn h1_failure(message_type : String, data : Bytes, error : HttpError) -> H1Diagnostic {
  let (preview_text, preview_hex) = preview(b"")
  {
    message_type,
    start_line: start_line_text(data),
    verb: "",
    target: "",
    version: "",
    status: 0,
    reason: "",
    headers: [],
    body: { framing: "unknown", length: 0, preview: preview_text, preview_hex },
    chunks: [],
    trailers: [],
    consumed: 0,
    remaining: data.length(),
    issue: Some({ code: issue_code(error), message: error.to_string(), offset: locate_issue(data, error) }),
  }
}

fn chunk_diagnostics(
  data : Bytes,
  framing : String,
) -> (Array[ChunkDiagnostic], Array[Header]) {
  if framing != "chunked" { return ([], []) }
  let (_, _, chunks, trailers) = decode_chunked_diagnostic(data, body_start_offset(data)) catch {
    _ => return ([], [])
  }
  (chunks, trailers)
}

pub fn inspect_request(data : Bytes) -> H1Diagnostic {
  let (request, consumed) = try parse_request(data) catch { error => return h1_failure("request", data, error) }
  let framing = body_framing(request.headers)
  let (body_preview, body_preview_hex) = preview(request.body)
  let (chunks, trailers) = chunk_diagnostics(data, framing)
  {
    message_type: "request",
    start_line: start_line_text(data),
    verb: request.verb,
    target: request.target,
    version: request.version,
    status: 0,
    reason: "",
    headers: request.headers,
    body: { framing, length: request.body.length(), preview: body_preview, preview_hex: body_preview_hex },
    chunks,
    trailers,
    consumed,
    remaining: data.length() - consumed,
    issue: None,
  }
}

pub fn inspect_response(data : Bytes) -> H1Diagnostic {
  let (response, consumed) = try parse_response(data) catch { error => return h1_failure("response", data, error) }
  let framing = body_framing(response.headers)
  let (body_preview, body_preview_hex) = preview(response.body)
  let (chunks, trailers) = chunk_diagnostics(data, framing)
  {
    message_type: "response",
    start_line: start_line_text(data),
    verb: "",
    target: "",
    version: response.version,
    status: response.status,
    reason: response.reason,
    headers: response.headers,
    body: { framing, length: response.body.length(), preview: body_preview, preview_hex: body_preview_hex },
    chunks,
    trailers,
    consumed,
    remaining: data.length() - consumed,
    issue: None,
  }
}

pub fn inspect(data : Bytes) -> H1Diagnostic {
  let request = inspect_request(data)
  match request.issue {
    None => return request
    Some(issue) if issue.code != "InvalidLine" => return request
    Some(_) => inspect_response(data)
  }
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


/// Parse a pipelined sequence of HTTP/1.x requests sharing one buffer.
pub fn parse_request_pipeline(data : Bytes) -> Array[Request] raise HttpError {
  let requests : Array[Request] = []
  let mut offset = 0
  while offset < data.length() {
    let remaining = data.get_view(start=offset, end=data.length()).unwrap().to_owned()
    let (request, consumed) = parse_request(remaining)
    if consumed <= 0 { raise HttpError::InvalidLine }
    requests.push(request)
    offset += consumed
  }
  requests
}

/// Parse a pipelined sequence of HTTP/1.x responses sharing one buffer.
pub fn parse_response_pipeline(data : Bytes) -> Array[Response] raise HttpError {
  let responses : Array[Response] = []
  let mut offset = 0
  while offset < data.length() {
    let remaining = data.get_view(start=offset, end=data.length()).unwrap().to_owned()
    let (response, consumed) = parse_response(remaining)
    if consumed <= 0 { raise HttpError::InvalidLine }
    responses.push(response)
    offset += consumed
  }
  responses
}

fn hex_lower(value : Int) -> String {
  let digits = "0123456789abcdef".to_array()
  let builder = StringBuilder::StringBuilder()
  let mut n = value
  if n == 0 {
    builder.write_char('0')
    return builder.to_string()
  }
  let reversed : Array[Char] = []
  while n > 0 {
    reversed.push(digits[n % 16])
    n = n / 16
  }
  for i in 0..<reversed.length() {
    builder.write_char(reversed[reversed.length() - 1 - i])
  }
  builder.to_string()
}

fn encode_chunked_body(body : Bytes, chunk_size : Int) -> Array[Byte] {
  let out : Array[Byte] = []
  let size = if chunk_size <= 0 { 1 } else { chunk_size }
  let mut pos = 0
  while pos < body.length() {
    let end = (pos + size).min(body.length())
    let chunk = body.get_view(start=pos, end=end).unwrap().to_owned()
    let header_bytes = @utf8.encode(hex_lower(end - pos) + "\r\n").to_array()
    for byte in header_bytes { out.push(byte) }
    for byte in chunk.iter() { out.push(byte) }
    out.push(13)
    out.push(10)
    pos = end
  }
  let terminal = @utf8.encode("0\r\n\r\n").to_array()
  for byte in terminal { out.push(byte) }
  out
}

fn encode_message_head(start_line : String, headers : Array[Header], chunked : Bool) -> Array[Byte] {
  let out = StringBuilder::StringBuilder()
  out.write_string(start_line + "\r\n")
  for header in headers {
    let lower = header.name.to_lower()
    if chunked && (lower == "content-length" || lower == "transfer-encoding") { continue }
    out.write_string(header.name + ": " + header.value + "\r\n")
  }
  if chunked { out.write_string("Transfer-Encoding: chunked\r\n") }
  out.write_string("\r\n")
  @utf8.encode(out.to_string()).to_array()
}

/// Encode a request with a chunked body (drops any existing Content-Length /
/// Transfer-Encoding header and writes `Transfer-Encoding: chunked`).
pub fn encode_request_chunked(request : Request, chunk_size : Int) -> Bytes {
  let out = encode_message_head(request.verb + " " + request.target + " " + request.version, request.headers, true)
  let body = encode_chunked_body(request.body, chunk_size)
  for byte in body { out.push(byte) }
  Bytes::from_array(out[:])
}

/// Encode a response with a chunked body.
pub fn encode_response_chunked(response : Response, chunk_size : Int) -> Bytes {
  let out = encode_message_head(response.version + " " + response.status.to_string() + " " + response.reason, response.headers, true)
  let body = encode_chunked_body(response.body, chunk_size)
  for byte in body { out.push(byte) }
  Bytes::from_array(out[:])
}

/// Persistent-connection decision for HTTP/1.x (Connection header + version).
pub fn keep_alive(version : String, headers : Array[Header]) -> Bool {
  let mut close = false
  let mut explicit_keep = false
  for header in headers {
    if header.name.to_lower() == "connection" {
      let value = header.value.to_lower()
      if value.contains("close") { close = true }
      if value.contains("keep-alive") { explicit_keep = true }
    }
  }
  if close { return false }
  if explicit_keep { return true }
  version == "HTTP/1.1"
}

pub extend Header with Eq::{equal, not_equal}
pub extend Header with @debug.Debug::{to_repr}
pub extend BodyDiagnostic with Eq::{equal, not_equal}
pub extend BodyDiagnostic with @debug.Debug::{to_repr}
pub extend ChunkDiagnostic with Eq::{equal, not_equal}
pub extend ChunkDiagnostic with @debug.Debug::{to_repr}
pub extend H1Issue with Eq::{equal, not_equal}
pub extend H1Issue with @debug.Debug::{to_repr}
pub extend H1Diagnostic with Eq::{equal, not_equal}
pub extend H1Diagnostic with @debug.Debug::{to_repr}
pub extend Request with Eq::{equal, not_equal}
pub extend Request with @debug.Debug::{to_repr}
pub extend Response with Eq::{equal, not_equal}
pub extend Response with @debug.Debug::{to_repr}
pub extend HttpError with Eq::{equal, not_equal}
pub extend HttpError with @debug.Debug::{to_repr}
pub extend HttpError with Show::{to_string, output}
