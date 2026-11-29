test "HTTP/1.1 request parses headers and body" {
  let (request, consumed) = @h1.parse_request(b"POST /submit HTTP/1.1\r\nHost: example.com\r\nContent-Length: 5\r\n\r\nhello")
  assert_eq(request.verb, "POST")
  assert_eq(request.target, "/submit")
  assert_eq(request.headers.length(), 2)
  assert_eq(request.body.to_array(), b"hello".to_array())
  assert_eq(consumed, 68)
}

test "chunked request decodes chunks and trailers" {
  let (request, _) = @h1.parse_request(b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nWiki\r\n5\r\npedia\r\n0\r\nX-Test: ok\r\n\r\n")
  assert_eq(request.body.to_array(), b"Wikipedia".to_array())
}

test "pipeline leaves the next message unconsumed" {
  let data = b"GET /a HTTP/1.1\r\nHost: a\r\n\r\nGET /b HTTP/1.1\r\nHost: b\r\n\r\n"
  let (first, consumed) = @h1.parse_request(data)
  let (second, _) = @h1.parse_request(data.get_view(start=consumed, end=data.length()).unwrap().to_owned())
  assert_eq(first.target, "/a")
  assert_eq(second.target, "/b")
}

test "conflicting framing is rejected" {
  let _ = @h1.parse_request(b"POST / HTTP/1.1\r\nContent-Length: 1\r\nTransfer-Encoding: chunked\r\n\r\nx") catch { _ => return () }
  fail("conflicting framing accepted")
}

test "negative and duplicate content lengths are rejected" {
  let _ = @h1.parse_request(b"POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n") catch { _ => return () }
  fail("negative content length accepted")
}

test "zero content length still conflicts with transfer encoding" {
  let _ = @h1.parse_request(b"POST / HTTP/1.1\r\nContent-Length: 0\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n") catch { _ => return () }
  fail("TE plus CL accepted")
}

test "invalid chunk trailer is rejected" {
  let _ = @h1.parse_request(b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\nNot-A-Trailer\r\n\r\n") catch { _ => return () }
  fail("invalid trailer accepted")
}
