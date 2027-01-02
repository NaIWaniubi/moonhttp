pub(all) enum FrameType {
  Data
  Headers
  Priority
  RstStream
  Settings
  PushPromise
  Ping
  GoAway
  WindowUpdate
  Continuation
  Unknown(Int)
} derive(Eq, Debug)

pub(all) enum StreamState {
  Idle
  Open
  HalfClosedLocal
  HalfClosedRemote
  ReservedLocal
  ReservedRemote
  Closed
} derive(Eq, Debug)

pub(all) struct Frame {
  kind : FrameType
  flags : Int
  stream_id : Int
  payload : Bytes
} derive(Eq, Debug)

pub(all) struct Stream {
  id : Int
  mut state : StreamState
  mut send_window : Int64
  mut recv_window : Int64
} derive(Eq, Debug)

pub(all) enum Event {
  Headers(Int, Array[@h1.Header])
  Data(Int, Bytes)
  Reset(Int, Int)
  GoAway(Int, Int, Bytes)
  Settings(Array[(Int, UInt32)])
  WindowUpdate(Int, Int)
  PushPromise(Int, Int, Array[@h1.Header])
} derive(Eq, Debug)

pub(all) struct StreamSnapshot {
  id : Int
  state : StreamState
  send_window : Int64
  recv_window : Int64
} derive(Eq, Debug)

pub(all) struct ConnectionSnapshot {
  state : String
  send_window : Int64
  recv_window : Int64
  initial_window_size : Int64
  peer_max_frame_size : Int
  next_stream_id : Int
  continuation_stream : Int?
  streams : Array[StreamSnapshot]
} derive(Eq, Debug)

pub(all) struct FrameSnapshot {
  index : Int
  offset : Int
  kind : FrameType
  flags : Int
  stream_id : Int
  length : Int
  payload : Bytes
  payload_preview : String
} derive(Eq, Debug)

pub(all) struct FrameTrace {
  index : Int
  offset : Int
  frame : FrameSnapshot
  before : ConnectionSnapshot
  after : ConnectionSnapshot
  events : Array[Event]
  settings : Array[(Int, UInt32)]
} derive(Eq, Debug)

pub(all) struct H2Issue {
  code : String
  message : String
  offset : Int
} derive(Eq, Debug)

pub(all) struct H2Diagnostic {
  frames : Array[FrameSnapshot]
  trace : Array[FrameTrace]
  connection : ConnectionSnapshot
  issue : H2Issue?
} derive(Eq, Debug)

pub(all) struct Connection {
  is_client : Bool
  mut streams : @hashmap.HashMap[Int, Stream]
  encoder : @hpack.Encoder
  decoder : @hpack.Decoder
  mut next_stream_id : Int
  mut send_window : Int64
  mut recv_window : Int64
  mut peer_max_frame_size : Int
  mut initial_window_size : Int64
  mut pending : Array[Frame]
  mut continuation_stream : Int?
  mut continuation_flags : Int
  mut continuation : Array[Byte]
  mut continuation_promised : Int?
  mut peer_goaway : Bool
  mut local_goaway : Bool
  mut auto_window_update : Bool
  mut pending_settings_acks : Int
  mut peer_max_concurrent_streams : Int?
}

pub(all) suberror H2Error {
  Truncated
  InvalidFrame
  InvalidStream
  Protocol
  FlowControl
  Compression
  InvalidSettings
  Closed
  Refused
} derive(Eq, Debug)

pub impl Show for H2Error with fn output(self : H2Error, logger : &Logger) -> Unit {
  match self {
    Truncated => logger.write_string("truncated HTTP/2 frame")
    InvalidFrame => logger.write_string("invalid HTTP/2 frame")
    InvalidStream => logger.write_string("invalid HTTP/2 stream state")
    Protocol => logger.write_string("HTTP/2 protocol error")
    FlowControl => logger.write_string("HTTP/2 flow-control error")
    Compression => logger.write_string("HTTP/2 header compression error")
    InvalidSettings => logger.write_string("invalid HTTP/2 SETTINGS")
    Closed => logger.write_string("HTTP/2 stream is closed")
    Refused => logger.write_string("HTTP/2 stream limit refused")
  }
}

pub let flag_end_stream : Int = 0x01
pub let flag_ack : Int = 0x01
pub let flag_end_headers : Int = 0x04
pub let flag_padded : Int = 0x08
pub let flag_priority : Int = 0x20

fn read_u24(data : Bytes, offset : Int) -> Int {
  (data[offset].to_int() << 16) | (data[offset + 1].to_int() << 8) | data[offset + 2].to_int()
}

fn write_u24(out : Array[Byte], value : Int) -> Unit {
  out.push(((value >> 16) & 0xFF).to_byte())
  out.push(((value >> 8) & 0xFF).to_byte())
  out.push((value & 0xFF).to_byte())
}

fn read_u32(data : Bytes, offset : Int) -> Int {
  (data[offset].to_int() << 24) |
  (data[offset + 1].to_int() << 16) |
  (data[offset + 2].to_int() << 8) |
  data[offset + 3].to_int()
}

fn read_u32_unsigned(data : Bytes, offset : Int) -> UInt32 {
  (data[offset].to_int().reinterpret_as_uint() << 24) |
  (data[offset + 1].to_int().reinterpret_as_uint() << 16) |
  (data[offset + 2].to_int().reinterpret_as_uint() << 8) |
  data[offset + 3].to_int().reinterpret_as_uint()
}

fn write_u32(out : Array[Byte], value : Int) -> Unit {
  out.push(((value >> 24) & 0xFF).to_byte())
  out.push(((value >> 16) & 0xFF).to_byte())
  out.push(((value >> 8) & 0xFF).to_byte())
  out.push((value & 0xFF).to_byte())
}

fn frame_type(value : Int) -> FrameType {
  match value {
    0 => Data
    1 => Headers
    2 => Priority
    3 => RstStream
    4 => Settings
    5 => PushPromise
    6 => Ping
    7 => GoAway
    8 => WindowUpdate
    9 => Continuation
    _ => Unknown(value)
  }
}

fn frame_type_code(kind : FrameType) -> Int {
  match kind {
    Data => 0
    Headers => 1
    Priority => 2
    RstStream => 3
    Settings => 4
    PushPromise => 5
    Ping => 6
    GoAway => 7
    WindowUpdate => 8
    Continuation => 9
    Unknown(value) => value
  }
}

pub fn parse_frame(data : Bytes) -> (Frame, Int) raise H2Error {
  if data.length() < 9 { raise H2Error::Truncated }
  let length = read_u24(data, 0)
  if length > 0xFF_FFFF { raise H2Error::InvalidFrame }
  let consumed = 9 + length
  if data.length() < consumed { raise H2Error::Truncated }
  let stream_field = read_u32(data, 5)
  if (stream_field & 0x8000_0000) != 0 { raise H2Error::InvalidFrame }
  let kind = frame_type(data[3].to_int())
  let frame : Frame = {
    kind,
    flags: data[4].to_int(),
    stream_id: stream_field & 0x7FFF_FFFF,
    payload: data.get_view(start=9, end=consumed).unwrap().to_owned(),
  }
  (frame, consumed)
}

pub fn encode_frame(frame : Frame) -> Bytes {
  if frame.stream_id < 0 || frame.stream_id > 0x7FFF_FFFF || frame.payload.length() > 0xFF_FFFF {
    abort("invalid HTTP/2 frame fields")
  }
  let out : Array[Byte] = []
  write_u24(out, frame.payload.length())
  out.push(frame_type_code(frame.kind).to_byte())
  out.push(frame.flags.to_byte())
  write_u32(out, frame.stream_id)
  for byte in frame.payload.iter() { out.push(byte) }
  Bytes::from_array(out[:])
}

pub fn encode_settings(settings : Array[(Int, UInt32)]) -> Bytes {
  let out : Array[Byte] = []
  for (id, value) in settings {
    write_u16(out, id)
    write_u32(out, value.reinterpret_as_int())
  }
  Bytes::from_array(out[:])
}

fn write_u16(out : Array[Byte], value : Int) -> Unit {
  out.push(((value >> 8) & 0xFF).to_byte())
  out.push((value & 0xFF).to_byte())
}

pub fn parse_settings(frame : Frame) -> Array[(Int, UInt32)] raise H2Error {
  if frame.kind != Settings || frame.stream_id != 0 || frame.payload.length() % 6 != 0 {
    raise H2Error::InvalidSettings
  }
  let settings : Array[(Int, UInt32)] = []
  let mut pos = 0
  while pos < frame.payload.length() {
    let id = (frame.payload[pos].to_int() << 8) | frame.payload[pos + 1].to_int()
    let value = read_u32_unsigned(frame.payload, pos + 2)
    settings.push((id, value))
    pos += 6
  }
  settings
}

pub fn Connection::new(is_client : Bool) -> Connection {
  {
    is_client,
    streams: @hashmap.HashMap([]),
    encoder: @hpack.Encoder::new(4096),
    decoder: @hpack.Decoder::new(4096),
    next_stream_id: if is_client { 1 } else { 2 },
    send_window: 65_535L,
    recv_window: 65_535L,
    peer_max_frame_size: 16_384,
    initial_window_size: 65_535L,
    pending: [],
    continuation_stream: None,
    continuation_flags: 0,
    continuation: [],
    continuation_promised: None,
    peer_goaway: false,
    local_goaway: false,
    auto_window_update: false,
    pending_settings_acks: 0,
    peer_max_concurrent_streams: None,
  }
}

fn sorted_stream_snapshots(streams : Array[StreamSnapshot]) -> Array[StreamSnapshot] {
  let mut sorted : Array[StreamSnapshot] = []
  for stream in streams {
    let next : Array[StreamSnapshot] = []
    let mut inserted = false
    for existing in sorted {
      if !inserted && existing.id > stream.id {
        next.push(stream)
        inserted = true
      }
      next.push(existing)
    }
    if !inserted { next.push(stream) }
    sorted = next
  }
  sorted
}

pub fn Connection::snapshot(self : Connection) -> ConnectionSnapshot {
  let streams : Array[StreamSnapshot] = []
  for (_, stream) in self.streams {
    streams.push({
      id: stream.id,
      state: stream.state,
      send_window: stream.send_window,
      recv_window: stream.recv_window,
    })
  }
  {
    state: if self.continuation_stream is Some(_) {
      "continuation"
    } else if self.peer_goaway || self.local_goaway {
      "goaway"
    } else {
      "open"
    },
    send_window: self.send_window,
    recv_window: self.recv_window,
    initial_window_size: self.initial_window_size,
    peer_max_frame_size: self.peer_max_frame_size,
    next_stream_id: self.next_stream_id,
    continuation_stream: self.continuation_stream,
    streams: sorted_stream_snapshots(streams),
  }
}

fn frame_snapshot(index : Int, offset : Int, frame : Frame) -> FrameSnapshot {
  let end = frame.payload.length().min(64)
  let preview_bytes = frame.payload.get_view(start=0, end=end).unwrap().to_owned()
  {
    index,
    offset,
    kind: frame.kind,
    flags: frame.flags,
    stream_id: frame.stream_id,
    length: frame.payload.length(),
    payload: frame.payload,
    payload_preview: @utf8.decode_lossy(preview_bytes),
  }
}

fn h2_issue_code(error : H2Error) -> String {
  match error {
    Truncated => "Truncated"
    InvalidFrame => "InvalidFrame"
    InvalidStream => "InvalidStream"
    Protocol => "Protocol"
    FlowControl => "FlowControl"
    Compression => "Compression"
    InvalidSettings => "InvalidSettings"
    Closed => "Closed"
    Refused => "Refused"
  }
}

pub fn Connection::trace_frames(self : Connection, data : Bytes) -> H2Diagnostic {
  let frames : Array[FrameSnapshot] = []
  let trace : Array[FrameTrace] = []
  let mut offset = 0
  while offset < data.length() {
    let remaining = data.get_view(start=offset, end=data.length()).unwrap().to_owned()
    let before = self.snapshot()
    let (frame, consumed) = try parse_frame(remaining) catch { error =>
      {
      return {
        frames,
        trace,
        connection: self.snapshot(),
        issue: Some({ code: h2_issue_code(error), message: error.to_string(), offset }),
      }
      }
    }
    let snapshot = frame_snapshot(frames.length(), offset, frame)
    frames.push(snapshot)
    let events = try self.handle_frame(frame) catch { error =>
      {
      trace.push({
        index: snapshot.index,
        offset,
        frame: snapshot,
        before,
        after: self.snapshot(),
        events: [],
        settings: [],
      })
      return {
        frames,
        trace,
        connection: self.snapshot(),
        issue: Some({ code: h2_issue_code(error), message: error.to_string(), offset }),
      }
      }
    }
    let settings : Array[(Int, UInt32)] = if frame.kind == Settings {
      parse_settings(frame) catch { _ => [] }
    } else {
      []
    }
    trace.push({
      index: snapshot.index,
      offset,
      frame: snapshot,
      before,
      after: self.snapshot(),
      events,
      settings,
    })
    offset += consumed
  }
  { frames, trace, connection: self.snapshot(), issue: None }
}

pub fn Connection::take_frames(self : Connection) -> Array[Frame] {
  let frames = self.pending
  self.pending = []
  frames
}

fn Connection::active_local_streams(self : Connection) -> Int {
  let mut count = 0
  for (id, stream) in self.streams {
    let local_initiated = if self.is_client { id % 2 == 1 } else { id % 2 == 0 }
    if local_initiated && (stream.state == Open || stream.state == HalfClosedLocal || stream.state == HalfClosedRemote) {
      count += 1
    }
  }
  count
}

pub fn Connection::open_stream(self : Connection, _headers : Array[@h1.Header]) -> Int raise H2Error {
  if self.peer_goaway || self.local_goaway { raise H2Error::Closed }
  match self.peer_max_concurrent_streams {
    Some(limit) => if self.active_local_streams() >= limit { raise H2Error::Refused }
    None => ()
  }
  let id = self.next_stream_id
  if id > 0x7FFF_FFFF { raise H2Error::InvalidStream }
  self.next_stream_id += 2
  self.streams.set(id, { id, state: Open, send_window: self.initial_window_size, recv_window: 65_535L })
  id
}

fn Connection::require_stream(self : Connection, id : Int) -> Stream raise H2Error {
  if id == 0 { raise H2Error::InvalidStream }
  match self.streams.get(id) {
    Some(stream) => stream
    None => raise H2Error::InvalidStream
  }
}

fn unpadded_payload(frame : Frame) -> Bytes raise H2Error {
  if (frame.flags & flag_padded) == 0 { return frame.payload }
  if frame.payload.length() == 0 { raise H2Error::InvalidFrame }
  let pad_length = frame.payload[0].to_int()
  if pad_length + 1 > frame.payload.length() { raise H2Error::InvalidFrame }
  frame.payload.get_view(start=1, end=frame.payload.length() - pad_length).unwrap().to_owned()
}

fn header_fragment(frame : Frame) -> Bytes raise H2Error {
  let payload = unpadded_payload(frame)
  if (frame.flags & flag_priority) == 0 { return payload }
  if payload.length() < 5 { raise H2Error::InvalidFrame }
  payload.get_view(start=5, end=payload.length()).unwrap().to_owned()
}

fn Connection::finish_headers(
  self : Connection,
  stream_id : Int,
  flags : Int,
  block : Bytes,
) -> Array[Event] raise H2Error {
  let stream = Connection::require_stream(self, stream_id)
  let headers = @hpack.decode(self.decoder, block) catch {
    _ => raise H2Error::Compression
  }
  if stream.state == ReservedRemote || stream.state == ReservedLocal {
    stream.state = Open
  }
  if (flags & flag_end_stream) != 0 {
    stream.state = if stream.state == HalfClosedLocal { Closed } else { HalfClosedRemote }
  }
  [Headers(stream_id, headers)]
}

fn Connection::finish_push_promise(
  self : Connection,
  stream_id : Int,
  _flags : Int,
  promised_id : Int,
  block : Bytes,
) -> Array[Event] raise H2Error {
  let headers = @hpack.decode(self.decoder, block) catch {
    _ => raise H2Error::Compression
  }
  self.streams.set(promised_id, {
    id: promised_id,
    state: ReservedRemote,
    send_window: self.initial_window_size,
    recv_window: 65_535L,
  })
  [PushPromise(stream_id, promised_id, headers)]
}

fn Connection::handle_push_promise(self : Connection, frame : Frame) -> Array[Event] raise H2Error {
  if !self.is_client { raise H2Error::Protocol }
  if frame.stream_id == 0 { raise H2Error::InvalidStream }
  let _ = Connection::require_stream(self, frame.stream_id)
  let payload = unpadded_payload(frame)
  if payload.length() < 4 { raise H2Error::InvalidFrame }
  let raw = read_u32(payload, 0)
  if (raw & 0x8000_0000) != 0 { raise H2Error::InvalidFrame }
  let promised_id = raw & 0x7FFF_FFFF
  if promised_id == 0 || promised_id % 2 != 0 { raise H2Error::Protocol }
  if self.streams.get(promised_id) is Some(_) { raise H2Error::Protocol }
  let fragment = payload.get_view(start=4, end=payload.length()).unwrap().to_owned()
  if (frame.flags & flag_end_headers) != 0 {
    return Connection::finish_push_promise(self, frame.stream_id, frame.flags, promised_id, fragment)
  }
  self.continuation_stream = Some(frame.stream_id)
  self.continuation_flags = frame.flags
  self.continuation_promised = Some(promised_id)
  self.continuation = fragment.to_array()
  []
}

fn Connection::handle_headers(self : Connection, frame : Frame) -> Array[Event] raise H2Error {
  if frame.stream_id == 0 { raise H2Error::InvalidStream }
  if self.streams.get(frame.stream_id) is None {
    let first_remote = if self.is_client { 2 } else { 1 }
    if frame.stream_id < first_remote || frame.stream_id % 2 != first_remote % 2 {
      raise H2Error::InvalidStream
    }
    self.streams.set(frame.stream_id, {
      id: frame.stream_id,
      state: Open,
      send_window: self.initial_window_size,
      recv_window: 65_535L,
    })
  }
  let stream = Connection::require_stream(self, frame.stream_id)
  if stream.state == Closed { raise H2Error::InvalidStream }
  let fragment = header_fragment(frame)
  if (frame.flags & flag_end_headers) != 0 {
    return Connection::finish_headers(self, frame.stream_id, frame.flags, fragment)
  }
  self.continuation_stream = Some(frame.stream_id)
  self.continuation_flags = frame.flags
  self.continuation_promised = None
  self.continuation = fragment.to_array()
  []
}

fn Connection::handle_continuation(self : Connection, frame : Frame) -> Array[Event] raise H2Error {
  match self.continuation_stream {
    None => raise H2Error::Protocol
    Some(stream_id) => {
      if frame.stream_id != stream_id { raise H2Error::Protocol }
      for byte in frame.payload.iter() { self.continuation.push(byte) }
      if self.continuation.length() > 65_536 { raise H2Error::Compression }
      if (frame.flags & flag_end_headers) == 0 { return [] }
      let block = Bytes::from_array(self.continuation[:])
      let flags = self.continuation_flags
      let promised = self.continuation_promised
      self.continuation_stream = None
      self.continuation_promised = None
      self.continuation = []
      match promised {
        Some(promised_id) =>
          Connection::finish_push_promise(self, stream_id, flags, promised_id, block)
        None => Connection::finish_headers(self, stream_id, flags, block)
      }
    }
  }
}

fn Connection::handle_data(self : Connection, frame : Frame) -> Array[Event] raise H2Error {
  let stream = Connection::require_stream(self, frame.stream_id)
  if stream.state != Open && stream.state != HalfClosedLocal {
    raise H2Error::InvalidStream
  }
  let payload = unpadded_payload(frame)
  let flow = payload.length().to_int64()
  if flow > self.recv_window || flow > stream.recv_window { raise H2Error::FlowControl }
  self.recv_window -= flow
  stream.recv_window -= flow
  if self.auto_window_update {
    if self.recv_window <= self.initial_window_size / 2 {
      let delta = self.initial_window_size - self.recv_window
      self.recv_window = self.initial_window_size
      self.pending.push({ kind: WindowUpdate, flags: 0, stream_id: 0, payload: encode_window_increment(delta) })
    }
    if stream.recv_window <= 32_767L {
      let delta = 65_535L - stream.recv_window
      stream.recv_window = 65_535L
      self.pending.push({ kind: WindowUpdate, flags: 0, stream_id: frame.stream_id, payload: encode_window_increment(delta) })
    }
  }
  if (frame.flags & flag_end_stream) != 0 {
    stream.state = if stream.state == HalfClosedLocal { Closed } else { HalfClosedRemote }
  }
  [Data(frame.stream_id, payload)]
}

fn Connection::apply_settings(self : Connection, settings : Array[(Int, UInt32)]) -> Unit raise H2Error {
  let mut new_initial = self.initial_window_size
  let mut new_peer_frame_size = self.peer_max_frame_size
  let mut new_max_concurrent = self.peer_max_concurrent_streams
  let simulated : @hashmap.HashMap[Int, Int64] = @hashmap.HashMap([])
  for (id, stream) in self.streams {
    simulated.set(id, stream.send_window)
  }
  for (id, value) in settings {
    if id == 1 {
      () // SETTINGS_HEADER_TABLE_SIZE accepts any UInt32.
    } else if id == 2 {
      if value > 1U { raise H2Error::InvalidSettings }
    } else if id == 3 {
      new_max_concurrent = Some(if value > 0x7FFF_FFFFU { 0x7FFF_FFFF } else { value.reinterpret_as_int() })
    } else if id == 4 {
      if value > 0x7FFF_FFFFU { raise H2Error::InvalidSettings }
      let next = value.to_int64()
      let delta = next - new_initial
      let updates : Array[(Int, Int64)] = []
      for (stream_id, current) in simulated.iter() {
        let adjusted = current + delta
        if adjusted > 2_147_483_647L || adjusted < -2_147_483_648L {
          raise H2Error::FlowControl
        }
        updates.push((stream_id, adjusted))
      }
      for (stream_id, adjusted) in updates {
        simulated.set(stream_id, adjusted)
      }
      new_initial = next
    } else if id == 5 {
      if value < 16_384U || value > 16_777_215U { raise H2Error::InvalidSettings }
      new_peer_frame_size = value.reinterpret_as_int()
    } else if id == 6 {
      () // SETTINGS_MAX_HEADER_LIST_SIZE accepts any UInt32.
    }
  }
  self.peer_max_frame_size = new_peer_frame_size
  self.initial_window_size = new_initial
  self.peer_max_concurrent_streams = new_max_concurrent
  for (stream_id, stream) in self.streams {
    stream.send_window = simulated.get(stream_id).unwrap_or(stream.send_window)
  }
}

fn Connection::handle_settings(self : Connection, frame : Frame) -> Array[Event] raise H2Error {
  let settings = parse_settings(frame)
  if (frame.flags & flag_ack) != 0 {
    if settings.length() != 0 { raise H2Error::InvalidSettings }
    if self.pending_settings_acks > 0 { self.pending_settings_acks -= 1 }
    return []
  }
  Connection::apply_settings(self, settings)
  self.pending.push({ kind: Settings, flags: flag_ack, stream_id: 0, payload: b"" })
  [Settings(settings)]
}

fn encode_window_increment(increment : Int64) -> Bytes {
  let out : Array[Byte] = []
  let value = increment.to_int()
  write_u32(out, value & 0x7FFF_FFFF)
  Bytes::from_array(out[:])
}

fn increment_window(current : Int64, increment : Int) -> Int64 raise H2Error {
  if increment <= 0 { raise H2Error::FlowControl }
  let next = current + increment.to_int64()
  if next > 2_147_483_647L { raise H2Error::FlowControl }
  next
}

fn Connection::handle_window_update(self : Connection, frame : Frame) -> Array[Event] raise H2Error {
  if frame.payload.length() != 4 { raise H2Error::InvalidFrame }
  let raw = read_u32(frame.payload, 0)
  if (raw & 0x8000_0000) != 0 { raise H2Error::FlowControl }
  let increment = raw & 0x7FFF_FFFF
  if frame.stream_id == 0 {
    self.send_window = increment_window(self.send_window, increment)
  } else {
    let stream = Connection::require_stream(self, frame.stream_id)
    stream.send_window = increment_window(stream.send_window, increment)
  }
  [WindowUpdate(frame.stream_id, increment)]
}

fn Connection::handle_rst(self : Connection, frame : Frame) -> Array[Event] raise H2Error {
  if frame.payload.length() != 4 { raise H2Error::InvalidFrame }
  let stream = Connection::require_stream(self, frame.stream_id)
  let code = read_u32(frame.payload, 0)
  stream.state = Closed
  [Reset(frame.stream_id, code)]
}

fn Connection::handle_goaway(self : Connection, frame : Frame) -> Array[Event] raise H2Error {
  if frame.payload.length() < 8 { raise H2Error::InvalidFrame }
  let last = read_u32(frame.payload, 0) & 0x7FFF_FFFF
  let code = read_u32(frame.payload, 4)
  let debug = frame.payload.get_view(start=8, end=frame.payload.length()).unwrap().to_owned()
  self.peer_goaway = true
  [GoAway(last, code, debug)]
}

fn Connection::handle_ping(self : Connection, frame : Frame) -> Array[Event] raise H2Error {
  if frame.stream_id != 0 || frame.payload.length() != 8 { raise H2Error::InvalidFrame }
  if (frame.flags & flag_ack) == 0 {
    self.pending.push({ kind: Ping, flags: flag_ack, stream_id: 0, payload: frame.payload })
  }
  []
}

pub fn Connection::handle_frame(self : Connection, frame : Frame) -> Array[Event] raise H2Error {
  if frame.stream_id < 0 || frame.stream_id > 0x7FFF_FFFF { raise H2Error::InvalidFrame }
  if self.continuation_stream is Some(_) && frame.kind != Continuation {
    raise H2Error::Protocol
  }
  match frame.kind {
    Data => Connection::handle_data(self, frame)
    Headers => Connection::handle_headers(self, frame)
    Settings => {
      if frame.stream_id != 0 { raise H2Error::InvalidStream }
      Connection::handle_settings(self, frame)
    }
    Ping => Connection::handle_ping(self, frame)
    GoAway => {
      if frame.stream_id != 0 { raise H2Error::InvalidStream }
      Connection::handle_goaway(self, frame)
    }
    WindowUpdate => Connection::handle_window_update(self, frame)
    RstStream => Connection::handle_rst(self, frame)
    Continuation => Connection::handle_continuation(self, frame)
    PushPromise => Connection::handle_push_promise(self, frame)
    Priority | Unknown(_) => []
  }
}

pub fn Connection::send_data(
  self : Connection,
  stream_id : Int,
  data : Bytes,
  end_stream : Bool,
) -> Array[Frame] raise H2Error {
  let stream = Connection::require_stream(self, stream_id)
  if stream.state != Open && stream.state != HalfClosedRemote { raise H2Error::Closed }
  let needed = data.length().to_int64()
  if needed > self.send_window || needed > stream.send_window { raise H2Error::FlowControl }
  self.send_window -= needed
  stream.send_window -= needed
  let frames : Array[Frame] = []
  let mut pos = 0
  if data.length() == 0 {
    frames.push({ kind: Data, flags: if end_stream { flag_end_stream } else { 0 }, stream_id, payload: b"" })
  } else {
    while pos < data.length() {
      let remaining = data.length() - pos
      let size = remaining.min(self.peer_max_frame_size)
      let last = pos + size == data.length()
      let flags = if last && end_stream { flag_end_stream } else { 0 }
      frames.push({
        kind: Data,
        flags,
        stream_id,
        payload: data.get_view(start=pos, end=pos + size).unwrap().to_owned(),
      })
      pos += size
    }
  }
  if end_stream {
    stream.state = if stream.state == HalfClosedRemote { Closed } else { HalfClosedLocal }
  }
  frames
}

/// Queue a SETTINGS frame and track the expected ACK.
pub fn Connection::send_settings(self : Connection, settings : Array[(Int, UInt32)]) -> Array[Frame] raise H2Error {
  for (id, value) in settings {
    if id == 2 {
      if value > 1U { raise H2Error::InvalidSettings }
    } else if id == 4 {
      if value > 0x7FFF_FFFFU { raise H2Error::InvalidSettings }
    } else if id == 5 {
      if value < 16_384U || value > 16_777_215U { raise H2Error::InvalidSettings }
    }
  }
  self.pending_settings_acks += 1
  [{ kind: Settings, flags: 0, stream_id: 0, payload: encode_settings(settings) }]
}

/// Graceful shutdown: send GOAWAY and stop opening new streams.
pub fn Connection::goaway(self : Connection, last_stream_id : Int, code : Int, debug : Bytes) -> Array[Frame] raise H2Error {
  if last_stream_id < 0 || last_stream_id > 0x7FFF_FFFF { raise H2Error::InvalidFrame }
  let out : Array[Byte] = []
  write_u32(out, last_stream_id)
  write_u32(out, code)
  for byte in debug.iter() { out.push(byte) }
  self.local_goaway = true
  [{ kind: GoAway, flags: 0, stream_id: 0, payload: Bytes::from_array(out[:]) }]
}

fn concat_promised_id(promised_id : Int, fragment : Bytes) -> Bytes {
  let out : Array[Byte] = []
  write_u32(out, promised_id & 0x7FFF_FFFF)
  for byte in fragment.iter() { out.push(byte) }
  Bytes::from_array(out[:])
}

/// Server push: reserve an even stream id and encode PUSH_PROMISE (with
/// CONTINUATION frames when the header block exceeds peer_max_frame_size).
pub fn Connection::push_promise(
  self : Connection,
  stream_id : Int,
  headers : Array[@h1.Header],
) -> Array[Frame] raise H2Error {
  if self.is_client { raise H2Error::Protocol }
  if self.peer_goaway || self.local_goaway { raise H2Error::Closed }
  let stream = Connection::require_stream(self, stream_id)
  if stream.state != Open && stream.state != HalfClosedRemote { raise H2Error::Closed }
  let promised_id = self.next_stream_id
  if promised_id > 0x7FFF_FFFF { raise H2Error::InvalidStream }
  self.next_stream_id += 2
  let block = @hpack.encode(self.encoder, headers)
  let max_frame = self.peer_max_frame_size
  let frames : Array[Frame] = []
  if 4 + block.length() <= max_frame {
    frames.push({
      kind: PushPromise,
      flags: flag_end_headers,
      stream_id,
      payload: concat_promised_id(promised_id, block),
    })
  } else {
    let first_len = max_frame - 4
    frames.push({
      kind: PushPromise,
      flags: 0,
      stream_id,
      payload: concat_promised_id(promised_id, block.get_view(start=0, end=first_len).unwrap().to_owned()),
    })
    let mut pos = first_len
    while pos < block.length() {
      let size = (block.length() - pos).min(max_frame)
      let last = pos + size == block.length()
      frames.push({
        kind: Continuation,
        flags: if last { flag_end_headers } else { 0 },
        stream_id,
        payload: block.get_view(start=pos, end=pos + size).unwrap().to_owned(),
      })
      pos += size
    }
  }
  self.streams.set(promised_id, {
    id: promised_id,
    state: ReservedLocal,
    send_window: self.initial_window_size,
    recv_window: 65_535L,
  })
  frames
}

/// Send as much of `data` as the connection/stream flow-control windows and
/// peer_max_frame_size allow. Returns the frames and the number of bytes sent;
/// when bytes_sent < data.length() call again after WINDOW_UPDATE arrives.
pub fn Connection::send_data_stream(
  self : Connection,
  stream_id : Int,
  data : Bytes,
  end_stream : Bool,
) -> (Array[Frame], Int) raise H2Error {
  let stream = Connection::require_stream(self, stream_id)
  if stream.state != Open && stream.state != HalfClosedRemote { raise H2Error::Closed }
  if data.length() == 0 {
    if end_stream {
      if stream.state == HalfClosedRemote {
        stream.state = Closed
      } else {
        stream.state = HalfClosedLocal
      }
      return ([{ kind: Data, flags: flag_end_stream, stream_id, payload: b"" }], 0)
    }
    return ([], 0)
  }
  let window = self.send_window.min(stream.send_window)
  if window <= 0L { return ([], 0) }
  let allowed = data.length().min(window.to_int())
  let frames : Array[Frame] = []
  let mut pos = 0
  while pos < allowed {
    let size = (allowed - pos).min(self.peer_max_frame_size)
    let last_chunk = pos + size == data.length()
    let flags = if last_chunk && end_stream { flag_end_stream } else { 0 }
    frames.push({
      kind: Data,
      flags,
      stream_id,
      payload: data.get_view(start=pos, end=pos + size).unwrap().to_owned(),
    })
    pos += size
  }
  let flow = allowed.to_int64()
  self.send_window -= flow
  stream.send_window -= flow
  if end_stream && allowed == data.length() {
    stream.state = if stream.state == HalfClosedRemote { Closed } else { HalfClosedLocal }
  }
  (frames, allowed)
}

/// Automatically queue WINDOW_UPDATE frames when receive windows drop to half.
pub fn Connection::enable_auto_window_update(self : Connection) -> Unit {
  self.auto_window_update = true
}

/// Encode and queue HEADERS for a stream, splitting into CONTINUATION frames
/// when the header block exceeds peer_max_frame_size.
pub fn Connection::send_headers(
  self : Connection,
  stream_id : Int,
  headers : Array[@h1.Header],
  end_stream : Bool,
) -> Array[Frame] raise H2Error {
  let stream = Connection::require_stream(self, stream_id)
  if stream.state == ReservedLocal || stream.state == ReservedRemote {
    stream.state = Open
  }
  if stream.state != Open && stream.state != HalfClosedRemote {
    raise H2Error::Closed
  }
  let block = @hpack.encode(self.encoder, headers)
  let max_frame = self.peer_max_frame_size
  let frames : Array[Frame] = []
  if block.length() <= max_frame {
    frames.push({
      kind: Headers,
      flags: flag_end_headers | (if end_stream { flag_end_stream } else { 0 }),
      stream_id,
      payload: block,
    })
  } else {
    frames.push({
      kind: Headers,
      flags: if end_stream { flag_end_stream } else { 0 },
      stream_id,
      payload: block.get_view(start=0, end=max_frame).unwrap().to_owned(),
    })
    let mut pos = max_frame
    while pos < block.length() {
      let size = (block.length() - pos).min(max_frame)
      let last = pos + size == block.length()
      frames.push({
        kind: Continuation,
        flags: if last { flag_end_headers } else { 0 },
        stream_id,
        payload: block.get_view(start=pos, end=pos + size).unwrap().to_owned(),
      })
      pos += size
    }
  }
  if end_stream {
    stream.state = if stream.state == HalfClosedRemote { Closed } else { HalfClosedLocal }
  }
  frames
}

/// Client convenience: open a stream, send HEADERS, and send `body` as DATA.
/// Returns the new stream id and the frames to hand to the peer. If `body`
/// exceeds the current flow-control window, `send_data_stream` semantics apply
/// (the remaining bytes must be sent after WINDOW_UPDATE arrives).
pub fn Connection::send_request(
  self : Connection,
  headers : Array[@h1.Header],
  body : Bytes,
) -> (Int, Array[Frame]) raise H2Error {
  if !self.is_client { raise H2Error::Protocol }
  let stream_id = self.open_stream(headers)
  let frames : Array[Frame] = []
  for frame in self.send_headers(stream_id, headers, body.length() == 0) { frames.push(frame) }
  if body.length() > 0 {
    let (data_frames, _sent) = self.send_data_stream(stream_id, body, true)
    for frame in data_frames { frames.push(frame) }
  }
  (stream_id, frames)
}

/// Server convenience: send response HEADERS and DATA on an existing stream.
pub fn Connection::send_response(
  self : Connection,
  stream_id : Int,
  headers : Array[@h1.Header],
  body : Bytes,
) -> Array[Frame] raise H2Error {
  if self.is_client { raise H2Error::Protocol }
  let frames : Array[Frame] = []
  for frame in self.send_headers(stream_id, headers, body.length() == 0) { frames.push(frame) }
  if body.length() > 0 {
    let (data_frames, _sent) = self.send_data_stream(stream_id, body, true)
    for frame in data_frames { frames.push(frame) }
  }
  frames
}

pub extend FrameType with Eq::{equal, not_equal}
pub extend FrameType with @debug.Debug::{to_repr}
pub extend StreamState with Eq::{equal, not_equal}
pub extend StreamState with @debug.Debug::{to_repr}
pub extend Frame with Eq::{equal, not_equal}
pub extend Frame with @debug.Debug::{to_repr}
pub extend Stream with Eq::{equal, not_equal}
pub extend Stream with @debug.Debug::{to_repr}
pub extend Event with Eq::{equal, not_equal}
pub extend Event with @debug.Debug::{to_repr}
pub extend H2Error with Eq::{equal, not_equal}
pub extend H2Error with @debug.Debug::{to_repr}
pub extend H2Error with Show::{to_string, output}
pub extend StreamSnapshot with Eq::{equal, not_equal}
pub extend StreamSnapshot with @debug.Debug::{to_repr}
pub extend ConnectionSnapshot with Eq::{equal, not_equal}
pub extend ConnectionSnapshot with @debug.Debug::{to_repr}
pub extend FrameSnapshot with Eq::{equal, not_equal}
pub extend FrameSnapshot with @debug.Debug::{to_repr}
pub extend FrameTrace with Eq::{equal, not_equal}
pub extend FrameTrace with @debug.Debug::{to_repr}
pub extend H2Issue with Eq::{equal, not_equal}
pub extend H2Issue with @debug.Debug::{to_repr}
pub extend H2Diagnostic with Eq::{equal, not_equal}
pub extend H2Diagnostic with @debug.Debug::{to_repr}
