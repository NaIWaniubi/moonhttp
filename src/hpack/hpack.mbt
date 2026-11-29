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

pub(all) struct HpackTableEntry {
  index : Int
  name : String
  value : String
  size : Int
} derive(Eq, Debug)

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
} derive(Eq, Debug)

pub(all) struct HpackIssue {
  code : String
  message : String
  offset : Int
} derive(Eq, Debug)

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
} derive(Eq, Debug)

pub(all) suberror HpackError {
  Truncated
  InvalidInteger
  InvalidString
  TableOverflow
  InvalidRepresentation
} derive(Eq, Debug)

pub impl Show for HpackError with fn output(self : HpackError, logger : &Logger) -> Unit {
  match self {
    Truncated => logger.write_string("truncated HPACK block")
    InvalidInteger => logger.write_string("invalid HPACK integer")
    InvalidString => logger.write_string("invalid HPACK string")
    TableOverflow => logger.write_string("HPACK dynamic table overflow")
    InvalidRepresentation => logger.write_string("invalid HPACK representation")
  }
}

let static_table : ReadOnlyArray[(String, String)] = [
  (":authority", "www.example.com"),
  (":method", "GET"),
  (":method", "POST"),
  (":path", "/"),
  (":path", "/index.html"),
  (":scheme", "http"),
  (":scheme", "https"),
  (":status", "200"),
  (":status", "204"),
  (":status", "206"),
  (":status", "304"),
  (":status", "400"),
  (":status", "404"),
  (":status", "500"),
  ("accept-charset", "gzip, deflate"),
  ("accept-encoding", "gzip, deflate"),
  ("accept-language", ""),
  ("accept-ranges", ""),
  ("accept", ""),
  ("access-control-allow-origin", ""),
  ("age", ""),
  ("allow", ""),
  ("authorization", ""),
  ("cache-control", ""),
  ("content-disposition", ""),
  ("content-encoding", ""),
  ("content-language", ""),
  ("content-length", ""),
  ("content-location", ""),
  ("content-range", ""),
  ("content-type", ""),
  ("cookie", ""),
  ("date", ""),
  ("etag", ""),
  ("expect", ""),
  ("expires", ""),
  ("from", ""),
  ("host", ""),
  ("if-match", ""),
  ("if-modified-since", ""),
  ("if-none-match", ""),
  ("if-range", ""),
  ("if-unmodified-since", ""),
  ("last-modified", ""),
  ("link", ""),
  ("location", ""),
  ("max-forwards", ""),
  ("proxy-authenticate", ""),
  ("proxy-authorization", ""),
  ("range", ""),
  ("referer", ""),
  ("refresh", ""),
  ("retry-after", ""),
  ("server", ""),
  ("set-cookie", ""),
  ("strict-transport-security", ""),
  ("transfer-encoding", ""),
  ("user-agent", ""),
  ("vary", ""),
  ("via", ""),
  ("www-authenticate", ""),
]

fn entry_size(header : @h1.Header) -> Int {
  @utf8.encode(header.name).length() + @utf8.encode(header.value).length() + 32
}

fn table_snapshot(dynamic : Array[@h1.Header], next_index : Int) -> Array[HpackTableEntry] {
  let entries : Array[HpackTableEntry] = []
  for i in 0..<dynamic.length() {
    let header = dynamic[i]
    entries.push({
      index: next_index + i,
      name: header.name,
      value: header.value,
      size: entry_size(header),
    })
  }
  entries
}

fn hpack_issue_code(error : HpackError) -> String {
  match error {
    Truncated => "Truncated"
    InvalidInteger => "InvalidInteger"
    InvalidString => "InvalidString"
    TableOverflow => "TableOverflow"
    InvalidRepresentation => "InvalidRepresentation"
  }
}

fn hpack_issue_offset(data : Bytes, error : HpackError) -> Int {
  match error {
    Truncated | InvalidInteger | InvalidString => data.length()
    TableOverflow | InvalidRepresentation => 0
  }
}

fn empty_event(index : Int, kind : String) -> HpackEvent {
  {
    index,
    kind,
    table: "none",
    table_index: 0,
    name: "",
    value: "",
    name_huffman: false,
    value_huffman: false,
    indexed_name: false,
    incremental: false,
    table_action: "none",
  }
}

fn trim_table(encoder : Encoder) -> Unit {
  let mut size = 0
  for header in encoder.dynamic { size += entry_size(header) }
  while size > encoder.max_table_size && encoder.dynamic.length() > 0 {
    let removed = encoder.dynamic[0]
    encoder.dynamic = encoder.dynamic[1:].to_owned()
    size -= entry_size(removed)
  }
  encoder.dynamic_size = size
}

fn trim_decoder(decoder : Decoder) -> Unit {
  let mut size = 0
  for header in decoder.dynamic { size += entry_size(header) }
  while size > decoder.max_table_size && decoder.dynamic.length() > 0 {
    let removed = decoder.dynamic[0]
    decoder.dynamic = decoder.dynamic[1:].to_owned()
    size -= entry_size(removed)
  }
  decoder.dynamic_size = size
}

pub fn Encoder::new(max_table_size : Int) -> Encoder {
  { dynamic: [], dynamic_size: 0, max_table_size: max_table_size.max(0), next_index: static_table.length() + 1 }
}

pub fn Decoder::new(max_table_size : Int) -> Decoder {
  { dynamic: [], dynamic_size: 0, max_table_size: max_table_size.max(0), next_index: static_table.length() + 1 }
}

fn write_integer(out : Array[Byte], value : Int, prefix_bits : Int, first : Byte) -> Unit {
  let mask = (1 << prefix_bits) - 1
  if value < mask {
    out.push((first.to_int() | value).to_byte())
    return
  }
  out.push((first.to_int() | mask).to_byte())
  let mut remaining = value - mask
  while remaining >= 128 {
    out.push(((remaining % 128) + 128).to_byte())
    remaining = remaining / 128
  }
  out.push(remaining.to_byte())
}

fn read_integer(data : Bytes, pos : Int, prefix_bits : Int) -> (Int, Int) raise HpackError {
  let mut cursor = pos
  if cursor >= data.length() { raise HpackError::Truncated }
  let mask = (1 << prefix_bits) - 1
  let mut value = (data[cursor].to_int() & mask).to_int64()
  cursor += 1
  if value < mask.to_int64() { return (value.to_int(), cursor) }
  let mut shift = 0
  while true {
    if cursor >= data.length() { raise HpackError::Truncated }
    let byte = data[cursor].to_int()
    cursor += 1
    value = value + ((byte & 0x7F).to_int64() << shift)
    if value > 2_147_483_647L { raise HpackError::InvalidInteger }
    if byte < 128 { return (value.to_int(), cursor) }
    shift += 7
    if shift > 28 { raise HpackError::InvalidInteger }
  }
  raise HpackError::InvalidInteger
}

fn write_string(out : Array[Byte], value : String) -> Unit {
  let bytes = @utf8.encode(value)
  let payload : Array[Byte] = []
  let mut accumulator = 0
  let mut bits = 0
  for byte in bytes.iter() {
    let symbol = byte.to_int()
    let code = huffman_codes[symbol]
    let length = huffman_lengths[symbol]
    for i in 0..<length {
      accumulator = (accumulator << 1) | ((code >> (length - 1 - i)) & 1)
      bits += 1
      if bits == 8 {
        payload.push(accumulator.to_byte())
        accumulator = 0
        bits = 0
      }
    }
  }
  if bits > 0 {
    let padding = 8 - bits
    let padded = (accumulator << padding) | ((1 << padding) - 1)
    payload.push(padded.to_byte())
  }
  write_integer(out, payload.length(), 7, 0x80)
  for byte in payload.iter() { out.push(byte) }
}

fn decode_huffman(data : Bytes, start : Int, length : Int) -> String raise HpackError {
  let output : Array[Byte] = []
  let mut code = 0
  let mut bits = 0
  let end = start + length
  let mut pos = start
  while pos < end {
    let byte = data[pos].to_int()
    for i in 0..<8 {
      code = (code << 1) | ((byte >> (7 - i)) & 1)
      bits += 1
      if bits > 30 { raise HpackError::InvalidString }
      let mut matched = false
      for symbol in 0..<257 {
        if huffman_lengths[symbol] == bits && huffman_codes[symbol] == code {
          if symbol == 256 { raise HpackError::InvalidString }
          output.push(symbol.to_byte())
          code = 0
          bits = 0
          matched = true
          break
        }
      }
      if !matched && bits == 30 { raise HpackError::InvalidString }
    }
    pos += 1
  }
  if bits > 7 || code != (1 << bits) - 1 { raise HpackError::InvalidString }
  @utf8.decode(Bytes::from_array(output[:])) catch { _ => raise HpackError::InvalidString }
}

fn read_string_with_huffman(data : Bytes, pos : Int) -> (String, Int, Bool) raise HpackError {
  if pos >= data.length() { raise HpackError::Truncated }
  let huffman = (data[pos].to_int() & 0x80) != 0
  let (length, start) = read_integer(data, pos, 7)
  if length > data.length() - start { raise HpackError::Truncated }
  let value = if huffman {
    decode_huffman(data, start, length)
  } else {
    @utf8.decode(data.get_view(start=start, end=start + length).unwrap()) catch { _ => raise HpackError::InvalidString }
  }
  (value, start + length, huffman)
}

fn lookup(encoder : Encoder, header : @h1.Header) -> Int? {
  for i in 0..<static_table.length() {
    if static_table[i].0 == header.name && static_table[i].1 == header.value { return Some(i + 1) }
  }
  for i in 0..<encoder.dynamic.length() {
    if encoder.dynamic[i].name == header.name && encoder.dynamic[i].value == header.value {
      return Some(encoder.next_index + i)
    }
  }
  None
}

fn lookup_name(encoder : Encoder, name : String) -> Int? {
  for i in 0..<static_table.length() {
    if static_table[i].0 == name { return Some(i + 1) }
  }
  for i in 0..<encoder.dynamic.length() {
    if encoder.dynamic[i].name == name { return Some(encoder.next_index + i) }
  }
  None
}

fn encode_with_events(
  encoder : Encoder,
  headers : Array[@h1.Header],
  events : Array[HpackEvent],
) -> Bytes {
  let out : Array[Byte] = []
  for header in headers {
    match lookup(encoder, header) {
      Some(index) => {
        write_integer(out, index, 7, 0x80)
        let event = empty_event(events.length(), "indexed")
        event.table = if index <= static_table.length() { "static" } else { "dynamic" }
        event.table_index = index
        event.name = header.name
        event.value = header.value
        events.push(event)
      }
      None => {
        let event = empty_event(events.length(), "literal")
        event.name = header.name
        event.value = header.value
        event.value_huffman = true
        event.incremental = true
        match lookup_name(encoder, header.name) {
          Some(index) => {
            write_integer(out, index, 6, 0x40)
            write_string(out, header.value)
            event.indexed_name = true
            event.table = if index <= static_table.length() { "static" } else { "dynamic" }
            event.table_index = index
          }
          None => {
            out.push(0x40)
            write_string(out, header.name)
            write_string(out, header.value)
            event.name_huffman = true
          }
        }
        let size = entry_size(header)
        if size <= encoder.max_table_size {
          let next : Array[@h1.Header] = [header]
          for existing in encoder.dynamic { next.push(existing) }
          encoder.dynamic = next
          encoder.dynamic_size += size
          trim_table(encoder)
          event.table_action = "insert"
        } else {
          encoder.dynamic = []
          encoder.dynamic_size = 0
          event.table_action = "clear"
        }
        events.push(event)
      }
    }
  }
  Bytes::from_array(out[:])
}

pub fn encode(encoder : Encoder, headers : Array[@h1.Header]) -> Bytes {
  encode_with_events(encoder, headers, [])
}

pub fn encode_diagnostic(encoder : Encoder, headers : Array[@h1.Header]) -> HpackDiagnostic {
  let before = table_snapshot(encoder.dynamic, encoder.next_index)
  let events : Array[HpackEvent] = []
  let encoded = encode_with_events(encoder, headers, events)
  {
    operation: "encode",
    headers,
    encoded,
    table_size: encoder.max_table_size,
    dynamic_size: encoder.dynamic_size,
    dynamic_before: before,
    dynamic_after: table_snapshot(encoder.dynamic, encoder.next_index),
    events,
    issue: None,
  }
}

fn decoder_entry(decoder : Decoder, index : Int) -> @h1.Header raise HpackError {
  if index <= 0 { raise HpackError::InvalidInteger }
  if index <= static_table.length() {
    let (name, value) = static_table[index - 1]
    return { name, value }
  }
  let dynamic_index = index - static_table.length() - 1
  if dynamic_index >= decoder.dynamic.length() { raise HpackError::InvalidInteger }
  decoder.dynamic[dynamic_index]
}

fn read_literal(
  decoder : Decoder,
  data : Bytes,
  pos : Int,
  prefix_bits : Int,
) -> (@h1.Header, Int, Int, Bool, Bool) raise HpackError {
  let (index, next) = read_integer(data, pos, prefix_bits)
  if index == 0 {
    let (name, after_name, name_huffman) = read_string_with_huffman(data, next)
    let (value, after_value, value_huffman) = read_string_with_huffman(data, after_name)
    ({ name, value }, after_value, index, name_huffman, value_huffman)
  } else {
    let name = decoder_entry(decoder, index).name
    let (value, after_value, value_huffman) = read_string_with_huffman(data, next)
    ({ name, value }, after_value, index, false, value_huffman)
  }
}

fn decode_with_events(
  decoder : Decoder,
  data : Bytes,
  events : Array[HpackEvent],
) -> Array[@h1.Header] raise HpackError {
  let headers : Array[@h1.Header] = []
  let mut pos = 0
  let mut saw_header = false
  while pos < data.length() {
    let first = data[pos].to_int()
    if (first & 0x80) != 0 {
      let (index, next) = read_integer(data, pos, 7)
      let header = decoder_entry(decoder, index)
      headers.push(header)
      let event = empty_event(events.length(), "indexed")
      event.table = if index <= static_table.length() { "static" } else { "dynamic" }
      event.table_index = index
      event.name = header.name
      event.value = header.value
      events.push(event)
      pos = next
      saw_header = true
    } else if (first & 0x40) != 0 {
      let (header, next, name_index, name_huffman, value_huffman) = read_literal(decoder, data, pos, 6)
      pos = next
      headers.push(header)
      saw_header = true
      let event = empty_event(events.length(), "literal")
      event.name = header.name
      event.value = header.value
      event.name_huffman = name_huffman
      event.value_huffman = value_huffman
      event.indexed_name = name_index != 0
      event.incremental = true
      if name_index != 0 {
        event.table = if name_index <= static_table.length() { "static" } else { "dynamic" }
        event.table_index = name_index
      }
      let size = entry_size(header)
      if size <= decoder.max_table_size {
        let next_dynamic : Array[@h1.Header] = [header]
        for existing in decoder.dynamic { next_dynamic.push(existing) }
        decoder.dynamic = next_dynamic
        decoder.dynamic_size += size
        trim_decoder(decoder)
        event.table_action = "insert"
      } else {
        decoder.dynamic = []
        decoder.dynamic_size = 0
        event.table_action = "clear"
      }
      events.push(event)
    } else if (first & 0x20) != 0 {
      if saw_header { raise HpackError::InvalidRepresentation }
      let (size, next) = read_integer(data, pos, 5)
      if size > decoder.max_table_size { raise HpackError::InvalidRepresentation }
      decoder.max_table_size = size
      trim_decoder(decoder)
      let event = empty_event(events.length(), "table-size")
      event.value = size.to_string()
      event.table_action = "resize"
      events.push(event)
      pos = next
    } else {
      let (header, next, name_index, name_huffman, value_huffman) = read_literal(decoder, data, pos, 4)
      headers.push(header)
      let event = empty_event(events.length(), "literal")
      event.name = header.name
      event.value = header.value
      event.name_huffman = name_huffman
      event.value_huffman = value_huffman
      event.indexed_name = name_index != 0
      if name_index != 0 {
        event.table = if name_index <= static_table.length() { "static" } else { "dynamic" }
        event.table_index = name_index
      }
      events.push(event)
      pos = next
      saw_header = true
    }
  }
  headers
}

pub fn decode(decoder : Decoder, data : Bytes) -> Array[@h1.Header] raise HpackError {
  decode_with_events(decoder, data, [])
}

pub fn decode_diagnostic(decoder : Decoder, data : Bytes) -> HpackDiagnostic {
  let before = table_snapshot(decoder.dynamic, decoder.next_index)
  let events : Array[HpackEvent] = []
  let headers = try decode_with_events(decoder, data, events) catch { error =>
    return {
      operation: "decode",
      headers: [],
      encoded: data,
      table_size: decoder.max_table_size,
      dynamic_size: decoder.dynamic_size,
      dynamic_before: before,
      dynamic_after: table_snapshot(decoder.dynamic, decoder.next_index),
      events,
      issue: Some({ code: hpack_issue_code(error), message: error.to_string(), offset: hpack_issue_offset(data, error) }),
    }
  }
  {
    operation: "decode",
    headers,
    encoded: data,
    table_size: decoder.max_table_size,
    dynamic_size: decoder.dynamic_size,
    dynamic_before: before,
    dynamic_after: table_snapshot(decoder.dynamic, decoder.next_index),
    events,
    issue: None,
  }
}

pub extend HpackError with Eq::{equal, not_equal}
pub extend HpackError with @debug.Debug::{to_repr}
pub extend HpackError with Show::{to_string, output}
pub extend HpackTableEntry with Eq::{equal, not_equal}
pub extend HpackTableEntry with @debug.Debug::{to_repr}
pub extend HpackEvent with Eq::{equal, not_equal}
pub extend HpackEvent with @debug.Debug::{to_repr}
pub extend HpackIssue with Eq::{equal, not_equal}
pub extend HpackIssue with @debug.Debug::{to_repr}
pub extend HpackDiagnostic with Eq::{equal, not_equal}
pub extend HpackDiagnostic with @debug.Debug::{to_repr}
