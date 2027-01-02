fn[T] h2_fail(message : String) -> T {
  println(message)
  abort(message)
}

test "send_request and send_response complete a full exchange" {
  let client = @h2.Connection::new(true)
  let request_headers : Array[@h1.Header] = [
    { name: ":method", value: "POST" },
    { name: ":scheme", value: "https" },
    { name: ":authority", value: "example.com" },
    { name: ":path", value: "/echo" },
  ]
  let (stream_id, request_frames) = client.send_request(request_headers, b"ping") catch { error => h2_fail(error.to_string()) }
  assert_eq(stream_id, 1)
  assert_eq(request_frames.length(), 2)
  assert_eq(request_frames[0].kind, @h2.FrameType::Headers)
  assert_eq(request_frames[1].kind, @h2.FrameType::Data)

  let server = @h2.Connection::new(false)
  let server_events : Array[@h2.Event] = []
  for frame in request_frames {
    for event in server.handle_frame(frame) { server_events.push(event) }
  }
  assert_eq(server_events.length(), 2)

  let response_headers : Array[@h1.Header] = [
    { name: ":status", value: "200" },
    { name: "content-type", value: "text/plain" },
  ]
  let response_frames = server.send_response(stream_id, response_headers, b"pong") catch { error => h2_fail(error.to_string()) }
  assert_eq(response_frames.length(), 2)
  assert_eq(response_frames[0].kind, @h2.FrameType::Headers)
  assert_eq(response_frames[1].kind, @h2.FrameType::Data)

  let client_events : Array[@h2.Event] = []
  for frame in response_frames {
    for event in client.handle_frame(frame) { client_events.push(event) }
  }
  assert_eq(client_events.length(), 2)
  match client_events[0] {
    @h2.Event::Headers(id, headers) => {
      assert_eq(id, 1)
      assert_eq(headers[0].value, "200")
    }
    _ => h2_fail("expected response headers")
  }
  match client_events[1] {
    @h2.Event::Data(id, data) => {
      assert_eq(id, 1)
      assert_eq(data, b"pong")
    }
    _ => h2_fail("expected response data")
  }
  let snapshot = client.snapshot()
  assert_eq(snapshot.streams[0].state, @h2.StreamState::Closed)
}

test "send_headers splits large header blocks into continuation frames" {
  let client = @h2.Connection::new(true)
  let stream_id = client.open_stream(([] : Array[@h1.Header]))
  let big = StringBuilder::StringBuilder()
  for _ in 0..<4000 { big.write_string("abcdefgh") }
  let headers : Array[@h1.Header] = [
    { name: ":method", value: "GET" },
    { name: "x-big", value: big.to_string() },
  ]
  let frames = client.send_headers(stream_id, headers, true) catch { error => h2_fail(error.to_string()) }
  assert_true(frames.length() >= 2)
  assert_eq(frames[0].kind, @h2.FrameType::Headers)
  assert_eq(frames[0].flags & 0x01, 0x01)
  assert_eq(frames[0].flags & 0x04, 0)
  assert_eq(frames[frames.length() - 1].kind, @h2.FrameType::Continuation)
  assert_eq(frames[frames.length() - 1].flags & 0x04, 0x04)

  let server = @h2.Connection::new(false)
  let events : Array[@h2.Event] = []
  for frame in frames {
    for event in server.handle_frame(frame) { events.push(event) }
  }
  assert_eq(events.length(), 1)
  match events[0] {
    @h2.Event::Headers(id, received) => {
      assert_eq(id, stream_id)
      assert_eq(received.length(), 2)
      assert_eq(received[1].value.length(), 32_000)
    }
    _ => h2_fail("expected headers event after continuation")
  }
  let snapshot = server.snapshot()
  assert_eq(snapshot.streams[0].state, @h2.StreamState::HalfClosedRemote)
}

test "peer settings max concurrent streams limits open_stream" {
  let client = @h2.Connection::new(true)
  let settings : @h2.Frame = {
    kind: @h2.FrameType::Settings,
    flags: 0,
    stream_id: 0,
    payload: @h2.encode_settings([(3, 1U)]),
  }
  let _ = client.handle_frame(settings)
  let _ = client.open_stream(([] : Array[@h1.Header]))
  let _ = client.open_stream(([] : Array[@h1.Header])) catch { error =>
    {
      assert_eq(error, @h2.H2Error::Refused)
      return ()
    }
  }
  h2_fail("second concurrent stream accepted")
}

test "send_request and send_response reject the wrong peer role" {
  let server = @h2.Connection::new(false)
  let _ = server.send_request(([] : Array[@h1.Header]), b"") catch { error =>
    {
      assert_eq(error, @h2.H2Error::Protocol)
      return ()
    }
  }
  h2_fail("server send_request accepted")
  let client = @h2.Connection::new(true)
  let _ = client.send_response(1, ([] : Array[@h1.Header]), b"") catch { error =>
    {
      assert_eq(error, @h2.H2Error::Protocol)
      return ()
    }
  }
  h2_fail("client send_response accepted")
}
