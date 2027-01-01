fn big_byte_string(length : Int, value : Int) -> Bytes {
  let out : Array[Byte] = []
  for _ in 0..<length { out.push(value.to_byte()) }
  Bytes::from_array(out[:])
}

fn client_request_frame(stream_id : Int) -> @h2.Frame {
  let encoder = @hpack.Encoder::new(4096)
  let block = @hpack.encode(encoder, [
    { name: ":method", value: "GET" },
    { name: ":path", value: "/" },
  ])
  { kind: @h2.FrameType::Headers, flags: 0x04, stream_id, payload: block }
}

test "server push promise roundtrips to client and reserves the promised stream" {
  let server = @h2.Connection::new(false)
  let _ = server.handle_frame(client_request_frame(1))
  let promised : Array[@h1.Header] = [
    { name: ":method", value: "GET" },
    { name: ":path", value: "/app.js" },
    { name: ":status", value: "200" },
  ]
  let frames = server.push_promise(1, promised)
  assert_eq(frames.length(), 1)
  assert_eq(frames[0].kind, @h2.FrameType::PushPromise)
  let client = @h2.Connection::new(true)
  let client_stream = client.open_stream(([] : Array[@h1.Header]))
  assert_eq(client_stream, 1)
  let events = client.handle_frame(frames[0])
  assert_eq(events.length(), 1)
  match events[0] {
    @h2.Event::PushPromise(stream_id, promised_id, headers) => {
      assert_eq(stream_id, 1)
      assert_eq(promised_id, 2)
      assert_eq(headers.length(), 3)
      assert_eq(headers[1].value, "/app.js")
    }
    _ => fail("expected PushPromise event")
  }
  let snapshot = client.snapshot()
  let mut promised_state = @h2.StreamState::Idle
  for stream in snapshot.streams {
    if stream.id == 2 { promised_state = stream.state }
  }
  assert_eq(promised_state, @h2.StreamState::ReservedRemote)
}

test "large push promise header block splits into continuation frames" {
  let server = @h2.Connection::new(false)
  let _ = server.handle_frame(client_request_frame(1))
  let long_value = StringBuilder::StringBuilder()
  for _ in 0..<4000 { long_value.write_string("abcdefgh") }
  let promised : Array[@h1.Header] = [
    { name: ":status", value: "200" },
    { name: "x-large", value: long_value.to_string() },
  ]
  let frames = server.push_promise(1, promised)
  assert_true(frames.length() >= 2)
  assert_eq(frames[0].kind, @h2.FrameType::PushPromise)
  assert_eq(frames[0].flags & 0x04, 0)
  assert_eq(frames[frames.length() - 1].kind, @h2.FrameType::Continuation)
  assert_eq(frames[frames.length() - 1].flags & 0x04, 0x04)
  let client = @h2.Connection::new(true)
  let _ = client.open_stream(([] : Array[@h1.Header]))
  let events : Array[@h2.Event] = []
  for frame in frames {
    for event in client.handle_frame(frame) { events.push(event) }
  }
  assert_eq(events.length(), 1)
  match events[0] {
    @h2.Event::PushPromise(_, promised_id, headers) => {
      assert_eq(promised_id, 2)
      assert_eq(headers.length(), 2)
    }
    _ => fail("expected PushPromise event after continuation")
  }
}

test "push promise direction is enforced" {
  let client = @h2.Connection::new(true)
  let _ = client.open_stream(([] : Array[@h1.Header]))
  let _ = client.push_promise(1, ([{ name: ":path", value: "/" }] : Array[@h1.Header])) catch { error =>
    {
      assert_eq(error, @h2.H2Error::Protocol)
      return ()
    }
  }
  fail("client push_promise accepted")

  let server = @h2.Connection::new(false)
  let _ = server.handle_frame(client_request_frame(1))
  let push_frame : @h2.Frame = {
    kind: @h2.FrameType::PushPromise,
    flags: 0x04,
    stream_id: 1,
    payload: b"\x00\x00\x00\x02",
  }
  let _ = server.handle_frame(push_frame) catch { error =>
    {
      assert_eq(error, @h2.H2Error::Protocol)
      return ()
    }
  }
  fail("server accepted PUSH_PROMISE")
}

test "goaway stops new streams on both peers" {
  let server = @h2.Connection::new(false)
  let stream_id = server.open_stream(([] : Array[@h1.Header]))
  let frames = server.goaway(stream_id, 0, b"bye")
  assert_eq(frames.length(), 1)
  assert_eq(frames[0].kind, @h2.FrameType::GoAway)
  assert_eq(server.snapshot().state, "goaway")
  let _ = server.open_stream(([] : Array[@h1.Header])) catch { error =>
    {
      assert_eq(error, @h2.H2Error::Closed)
      return ()
    }
  }
  fail("server opened a stream after local GOAWAY")

  let client = @h2.Connection::new(true)
  let events = client.handle_frame(frames[0])
  assert_eq(events.length(), 1)
  match events[0] {
    @h2.Event::GoAway(last, code, debug) => {
      assert_eq(last, stream_id)
      assert_eq(code, 0)
      assert_eq(debug, b"bye")
    }
    _ => fail("expected GoAway event")
  }
  let _ = client.open_stream(([] : Array[@h1.Header])) catch { error =>
    {
      assert_eq(error, @h2.H2Error::Closed)
      return ()
    }
  }
  fail("client opened a stream after peer GOAWAY")
}

test "settings frame queues an ACK and tracks pending acks" {
  let server = @h2.Connection::new(false)
  let frames = server.send_settings([(1, 32768U)])
  assert_eq(frames.length(), 1)
  assert_eq(frames[0].kind, @h2.FrameType::Settings)
  assert_eq(server.pending_settings_acks, 1)
  let client = @h2.Connection::new(true)
  let events = client.handle_frame(frames[0])
  assert_eq(events.length(), 1)
  let acks = client.take_frames()
  assert_eq(acks.length(), 1)
  assert_eq(acks[0].flags & 0x01, 0x01)
  let _ = server.handle_frame(acks[0])
  assert_eq(server.pending_settings_acks, 0)
}

test "send_data_stream respects flow-control windows and resumes" {
  let connection = @h2.Connection::new(true)
  let stream_id = connection.open_stream(([] : Array[@h1.Header]))
  let data = big_byte_string(70_000, 65)
  let (first_frames, sent_first) = connection.send_data_stream(stream_id, data, true)
  assert_eq(sent_first, 65_535)
  assert_true(first_frames.length() >= 4)
  let mut saw_end = false
  for frame in first_frames {
    if (frame.flags & 0x01) != 0 { saw_end = true }
  }
  assert_false(saw_end)
  let increment = b"\x00\x00\x40\x00"
  let _ = connection.handle_frame({ kind: @h2.FrameType::WindowUpdate, flags: 0, stream_id: 0, payload: increment })
  let _ = connection.handle_frame({ kind: @h2.FrameType::WindowUpdate, flags: 0, stream_id, payload: increment })
  let remaining = data.get_view(start=sent_first, end=data.length()).unwrap().to_owned()
  let (second_frames, sent_second) = connection.send_data_stream(stream_id, remaining, true)
  assert_eq(sent_second, 70_000 - 65_535)
  assert_eq(second_frames[second_frames.length() - 1].flags & 0x01, 0x01)
  let snapshot = connection.snapshot()
  assert_eq(snapshot.streams[0].state, @h2.StreamState::HalfClosedLocal)
}

test "auto window update queues connection and stream updates" {
  let connection = @h2.Connection::new(false)
  connection.enable_auto_window_update()
  let stream_id = connection.open_stream(([] : Array[@h1.Header]))
  let chunk = big_byte_string(20_000, 65)
  let frame : @h2.Frame = { kind: @h2.FrameType::Data, flags: 0, stream_id, payload: chunk }
  let _ = connection.handle_frame(frame)
  assert_eq(connection.take_frames().length(), 0)
  let _ = connection.handle_frame(frame)
  let updates = connection.take_frames()
  assert_eq(updates.length(), 2)
  let mut saw_connection = false
  let mut saw_stream = false
  for update in updates {
    assert_eq(update.kind, @h2.FrameType::WindowUpdate)
    if update.stream_id == 0 { saw_connection = true }
    if update.stream_id == stream_id { saw_stream = true }
  }
  assert_true(saw_connection)
  assert_true(saw_stream)
}
