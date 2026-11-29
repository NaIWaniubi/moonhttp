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
  let headers : @h2.Frame = { kind: @h2.FrameType::Headers, flags: 0x05, stream_id: 1, payload: block }
  let header_events = connection.handle_frame(headers)
  assert_eq(header_events.length(), 1)
  let data : @h2.Frame = { kind: @h2.FrameType::Data, flags: 0x01, stream_id: 1, payload: b"ok" }
  let data_events = connection.handle_frame(data)
  assert_eq(data_events.length(), 1)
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
