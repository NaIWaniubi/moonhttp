fn headers_frame(stream_id : Int, end_stream : Bool) -> @h2.Frame {
  let encoder = @hpack.Encoder::new(4096)
  let block = @hpack.encode(encoder, [
    { name: ":method", value: "GET" },
    { name: ":path", value: "/" },
  ])
  {
    kind: @h2.FrameType::Headers,
    flags: if end_stream { 0x05 } else { 0x04 },
    stream_id,
    payload: block,
  }
}

fn data_frame(stream_id : Int, payload : Bytes, end_stream : Bool) -> @h2.Frame {
  { kind: @h2.FrameType::Data, flags: if end_stream { 0x01 } else { 0 }, stream_id, payload }
}

fn settings_frame(id : Int, value : UInt32) -> @h2.Frame {
  { kind: @h2.FrameType::Settings, flags: 0, stream_id: 0, payload: @h2.encode_settings([(id, value)]) }
}

fn assert_invalid_stream(connection : @h2.Connection, frame : @h2.Frame) -> Unit raise {
  let _ = connection.handle_frame(frame) catch { error =>
    {
      assert_eq(error, @h2.H2Error::InvalidStream)
      return ()
    }
  }
  fail("DATA accepted in an invalid stream state")
}

fn assert_invalid_settings(frame : @h2.Frame) -> Unit raise {
  let connection = @h2.Connection::new(false)
  let _ = connection.handle_frame(frame) catch { error =>
    {
      assert_eq(error, @h2.H2Error::InvalidSettings)
      return ()
    }
  }
  fail("out-of-range SETTINGS value accepted")
}

test "HTTP/2 frame header roundtrips and preserves pipeline bytes" {
  let frame : @h2.Frame = { kind: @h2.FrameType::Data, flags: 0x01, stream_id: 3, payload: b"abc" }
  let encoded = @h2.encode_frame(frame)
  assert_eq(encoded.length(), 12)
  let (decoded, consumed) = @h2.parse_frame(encoded)
  assert_eq(consumed, 12)
  assert_eq(decoded.kind, @h2.FrameType::Data)
  assert_eq(decoded.flags, 1)
  assert_eq(decoded.stream_id, 3)
  assert_eq(decoded.payload.to_array(), b"abc".to_array())
}

test "HTTP/2 rejects truncated frames and reserved stream bits" {
  let _ = @h2.parse_frame(b"\x00\x00\x03\x00") catch { _ => return () }
  fail("truncated frame accepted")
}

test "HTTP/2 ignores unknown frame types" {
  let (frame, consumed) = @h2.parse_frame(b"\x00\x00\x00\x42\x00\x00\x00\x00\x00")
  assert_eq(consumed, 9)
  assert_eq(frame.kind, @h2.FrameType::Unknown(66))
  let connection = @h2.Connection::new(true)
  assert_eq(connection.handle_frame(frame).length(), 0)
}

test "HTTP/2 rejects the reserved stream-id bit" {
  let _ = @h2.parse_frame(b"\x00\x00\x00\x04\x00\x80\x00\x00\x00") catch { _ => return () }
  fail("reserved stream-id bit accepted")
}

test "HTTP/2 settings frame encodes and decodes pairs" {
  let frame : @h2.Frame = { kind: @h2.FrameType::Settings, flags: 0, stream_id: 0, payload: b"\x00\x03\x00\x00\x00\x01" }
  let encoded = @h2.encode_frame(frame)
  let (decoded, _) = @h2.parse_frame(encoded)
  let settings = @h2.parse_settings(decoded)
  assert_eq(settings.length(), 1)
  assert_eq(settings[0].0, 3)
  assert_eq(settings[0].1, 1)
}

test "HTTP/2 client opens streams and sends data with flow control" {
  let connection = @h2.Connection::new(true)
  let stream_id = connection.open_stream(([
    { name: ":method", value: "GET" },
    { name: ":scheme", value: "https" },
    { name: ":authority", value: "example.com" },
    { name: ":path", value: "/" },
  ] : Array[@h1.Header]))
  assert_eq(stream_id, 1)
  let frames = connection.send_data(stream_id, b"hello", true)
  assert_eq(frames.length(), 1)
  assert_eq(frames[0].kind, @h2.FrameType::Data)
  assert_eq(frames[0].flags & 0x01, 1)
}

test "HTTP/2 receives HEADERS and DATA as ordered events" {
  let connection = @h2.Connection::new(false)
  let encoder = @hpack.Encoder::new(4096)
  let block = @hpack.encode(encoder, [
    { name: ":method", value: "GET" },
    { name: ":path", value: "/" },
  ])
  let headers : @h2.Frame = { kind: @h2.FrameType::Headers, flags: 0x04, stream_id: 1, payload: block }
  let header_events = connection.handle_frame(headers)
  assert_eq(header_events.length(), 1)
  let data : @h2.Frame = { kind: @h2.FrameType::Data, flags: 0x01, stream_id: 1, payload: b"ok" }
  let data_events = connection.handle_frame(data)
  assert_eq(data_events.length(), 1)
}

test "HTTP/2 DATA is accepted only in Open or HalfClosedLocal state" {
  let open = @h2.Connection::new(false)
  let open_id = open.open_stream(([] : Array[@h1.Header]))
  assert_eq(open.handle_frame(data_frame(open_id, b"a", false)).length(), 1)

  let local_conn = @h2.Connection::new(false)
  let local_id = local_conn.open_stream(([] : Array[@h1.Header]))
  let _ = local_conn.send_data(local_id, b"", true)
  assert_eq(local_conn.snapshot().streams[0].state, @h2.StreamState::HalfClosedLocal)
  assert_eq(local_conn.handle_frame(data_frame(local_id, b"b", true)).length(), 1)
  assert_eq(local_conn.snapshot().streams[0].state, @h2.StreamState::Closed)

  let remote = @h2.Connection::new(false)
  let _ = remote.handle_frame(headers_frame(1, true))
  assert_eq(remote.snapshot().streams[0].state, @h2.StreamState::HalfClosedRemote)
  assert_invalid_stream(remote, data_frame(1, b"c", false))

  let closed = @h2.Connection::new(false)
  let closed_id = closed.open_stream(([] : Array[@h1.Header]))
  let _ = closed.send_data(closed_id, b"", true)
  let _ = closed.handle_frame(data_frame(closed_id, b"d", true))
  assert_invalid_stream(closed, data_frame(closed_id, b"e", false))
}

test "HTTP/2 SETTINGS preserves unsigned 32-bit values" {
  let frame = settings_frame(6, 0xFFFF_FFFFU)
  let settings = @h2.parse_settings(frame)
  assert_eq(settings.length(), 1)
  assert_eq(settings[0].0, 6)
  assert_eq(settings[0].1.to_int64(), 4_294_967_295L)

  let connection = @h2.Connection::new(false)
  let events = connection.handle_frame(frame)
  assert_eq(events.length(), 1)
  match events[0] {
    @h2.Event::Settings(values) => assert_eq(values[0].1.to_int64(), 4_294_967_295L)
    _ => fail("missing SETTINGS event")
  }
}

test "HTTP/2 SETTINGS rejects out-of-range known values" {
  let invalid : Array[(Int, UInt32)] = [
    (2, 2U),
    (4, 0x8000_0000U),
    (5, 16_383U),
    (5, 16_777_216U),
    (5, 0x8000_0000U),
  ]
  for (id, value) in invalid {
    assert_invalid_settings(settings_frame(id, value))
  }
}

test "HTTP/2 assembles header blocks across CONTINUATION frames" {
  let connection = @h2.Connection::new(false)
  let encoder = @hpack.Encoder::new(4096)
  let block = @hpack.encode(encoder, [
    { name: ":method", value: "GET" },
    { name: ":path", value: "/continuation" },
  ])
  let split = block.length() / 2
  let first : @h2.Frame = {
    kind: @h2.FrameType::Headers,
    flags: 0,
    stream_id: 1,
    payload: block.get_view(start=0, end=split).unwrap().to_owned(),
  }
  assert_eq(connection.handle_frame(first).length(), 0)
  let last : @h2.Frame = {
    kind: @h2.FrameType::Continuation,
    flags: 0x04,
    stream_id: 1,
    payload: block.get_view(start=split, end=block.length()).unwrap().to_owned(),
  }
  let events = connection.handle_frame(last)
  assert_eq(events.length(), 1)
  assert_eq(events[0], @h2.Event::Headers(1, [
    { name: ":method", value: "GET" },
    { name: ":path", value: "/continuation" },
  ]))
}

test "HTTP/2 rejects flow-control window overflow" {
  let connection = @h2.Connection::new(true)
  let _ = connection.open_stream(([] : Array[@h1.Header]))
  let near_limit : @h2.Frame = {
    kind: @h2.FrameType::WindowUpdate,
    flags: 0,
    stream_id: 0,
    payload: b"\x7f\xff\x00\x00",
  }
  let _ = connection.handle_frame(near_limit)
  let overflow : @h2.Frame = {
    kind: @h2.FrameType::WindowUpdate,
    flags: 0,
    stream_id: 0,
    payload: b"\x00\x00\x00\x01",
  }
  let _ = connection.handle_frame(overflow) catch { _ => return () }
  fail("window overflow accepted")
}

test "HTTP/2 SETTINGS updates are atomic on validation failure" {
  let connection = @h2.Connection::new(true)
  let _ = connection.open_stream(([] : Array[@h1.Header]))
  let frame = @h2.encode_frame({ kind: @h2.FrameType::Settings, flags: 0, stream_id: 0, payload: @h2.encode_settings([(4, 0U), (2, 2U)]) })
  let _ = connection.handle_frame((@h2.parse_frame(frame).0)) catch { error =>
    {
      assert_eq(error, @h2.H2Error::InvalidSettings)
      assert_eq(connection.snapshot().initial_window_size, 65_535L)
      assert_eq(connection.snapshot().streams[0].send_window, 65_535L)
      return ()
    }
  }
  fail("invalid SETTINGS accepted")
}

test "HTTP/2 rejects HEADERS on a fully closed stream" {
  let connection = @h2.Connection::new(true)
  let stream_id = connection.open_stream(([] : Array[@h1.Header]))
  let _ = connection.send_data(stream_id, b"", true)
  let _ = connection.handle_frame(data_frame(stream_id, b"", true))
  let _ = connection.handle_frame(headers_frame(stream_id, true)) catch { error =>
    {
      assert_eq(error, @h2.H2Error::InvalidStream)
      return ()
    }
  }
  fail("HEADERS accepted on closed stream")
}

test "HTTP/2 trace captures multi-frame state transitions and windows" {
  let encoder = @hpack.Encoder::new(4096)
  let block = @hpack.encode(encoder, [
    { name: ":method", value: "GET" },
    { name: ":path", value: "/" },
  ])
  let frames : Array[@h2.Frame] = [
    { kind: @h2.FrameType::Settings, flags: 0, stream_id: 0, payload: b"" },
    { kind: @h2.FrameType::Headers, flags: 0x04, stream_id: 1, payload: block },
    { kind: @h2.FrameType::Data, flags: 0x01, stream_id: 1, payload: b"ok" },
  ]
  let raw : Array[Byte] = []
  for frame in frames {
    for byte in @h2.encode_frame(frame).iter() { raw.push(byte) }
  }
  let connection = @h2.Connection::new(false)
  let report = connection.trace_frames(Bytes::from_array(raw[:]))
  assert_eq(report.issue, None)
  assert_eq(report.frames.length(), 3)
  assert_eq(report.trace.length(), 3)
  assert_eq(report.trace[0].frame.kind, @h2.FrameType::Settings)
  assert_eq(report.trace[1].events.length(), 1)
  assert_eq(report.trace[1].after.streams[0].state, @h2.StreamState::Open)
  assert_eq(report.trace[2].after.streams[0].state, @h2.StreamState::HalfClosedRemote)
  assert_eq(report.connection.recv_window, 65_533L)
  assert_eq(report.connection.streams[0].recv_window, 65_533L)
}

test "HTTP/2 snapshot is read-only and sorted by stream id" {
  let connection = @h2.Connection::new(true)
  let first = connection.open_stream(([] : Array[@h1.Header]))
  let second = connection.open_stream(([] : Array[@h1.Header]))
  let snapshot = connection.snapshot()
  assert_eq(snapshot.streams.length(), 2)
  assert_eq(snapshot.streams[0].id, first)
  assert_eq(snapshot.streams[1].id, second)
  assert_eq(snapshot.send_window, 65_535L)
  assert_eq(snapshot.recv_window, 65_535L)
  assert_eq(connection.snapshot().send_window, snapshot.send_window)
}

test "HTTP/2 trace errors include frame offset" {
  let connection = @h2.Connection::new(false)
  let report = connection.trace_frames(b"\x00\x00")
  match report.issue {
    Some(issue) => {
      assert_eq(issue.code, "Truncated")
      assert_eq(issue.offset, 0)
    }
    None => fail("missing HTTP/2 issue")
  }
}

test "HTTP/2 GOAWAY moves connection snapshot out of open state" {
  let connection = @h2.Connection::new(false)
  let frame : @h2.Frame = {
    kind: @h2.FrameType::GoAway,
    flags: 0,
    stream_id: 0,
    payload: b"\x00\x00\x00\x01\x00\x00\x00\x00",
  }
  let report = connection.trace_frames(@h2.encode_frame(frame))
  assert_eq(report.issue, None)
  assert_eq(report.connection.state, "goaway")
}
