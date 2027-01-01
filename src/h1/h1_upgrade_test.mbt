fn concat_bytes(a : Bytes, b : Bytes) -> Bytes {
  let out : Array[Byte] = []
  for x in a.iter() { out.push(x) }
  for x in b.iter() { out.push(x) }
  Bytes::from_array(out[:])
}

fn has_header(headers : Array[@h1.Header], name : String) -> Bool {
  let mut found = false
  for header in headers {
    if header.name.to_lower() == name { found = true }
  }
  found
}

test "pipeline parses multiple requests from one buffer" {
  let first : @h1.Request = {
    verb: "GET",
    target: "/a",
    version: "HTTP/1.1",
    headers: [{ name: "Host", value: "example.com" }],
    body: b"",
  }
  let second : @h1.Request = {
    verb: "POST",
    target: "/b",
    version: "HTTP/1.1",
    headers: [{ name: "Host", value: "example.com" }, { name: "Content-Length", value: "5" }],
    body: b"hello",
  }
  let wire = concat_bytes(@h1.encode_request(first), @h1.encode_request(second))
  let parsed = @h1.parse_request_pipeline(wire)
  assert_eq(parsed.length(), 2)
  assert_eq(parsed[0].target, "/a")
  assert_eq(parsed[1].target, "/b")
  assert_eq(parsed[1].body, b"hello")
}

test "pipeline parses multiple responses from one buffer" {
  let first : @h1.Response = {
    status: 200,
    reason: "OK",
    version: "HTTP/1.1",
    headers: [{ name: "Content-Length", value: "2" }],
    body: b"ok",
  }
  let second : @h1.Response = {
    status: 404,
    reason: "Not Found",
    version: "HTTP/1.1",
    headers: [{ name: "Content-Length", value: "0" }],
    body: b"",
  }
  let wire = concat_bytes(@h1.encode_response(first), @h1.encode_response(second))
  let parsed = @h1.parse_response_pipeline(wire)
  assert_eq(parsed.length(), 2)
  assert_eq(parsed[0].status, 200)
  assert_eq(parsed[1].status, 404)
}

test "chunked request encoding roundtrips and replaces framing headers" {
  let request : @h1.Request = {
    verb: "POST",
    target: "/upload",
    version: "HTTP/1.1",
    headers: [{ name: "Host", value: "example.com" }, { name: "Content-Length", value: "11" }],
    body: b"hello world",
  }
  let wire = @h1.encode_request_chunked(request, 4)
  let (parsed, consumed) = @h1.parse_request(wire)
  assert_eq(consumed, wire.length())
  assert_eq(parsed.body, request.body)
  assert_true(has_header(parsed.headers, "transfer-encoding"))
  assert_false(has_header(parsed.headers, "content-length"))
}

test "chunked response encoding roundtrips" {
  let response : @h1.Response = {
    status: 200,
    reason: "OK",
    version: "HTTP/1.1",
    headers: [{ name: "Content-Type", value: "text/plain" }],
    body: b"chunked-body",
  }
  let wire = @h1.encode_response_chunked(response, 3)
  let (parsed, consumed) = @h1.parse_response(wire)
  assert_eq(consumed, wire.length())
  assert_eq(parsed.body, response.body)
  assert_eq(parsed.status, 200)
}

test "keep-alive defaults and Connection header overrides" {
  let empty : Array[@h1.Header] = []
  assert_true(@h1.keep_alive("HTTP/1.1", empty))
  assert_false(@h1.keep_alive("HTTP/1.0", empty))
  assert_false(@h1.keep_alive("HTTP/1.1", [{ name: "Connection", value: "close" }]))
  assert_true(@h1.keep_alive("HTTP/1.0", [{ name: "Connection", value: "Keep-Alive" }]))
}
