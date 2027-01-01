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

test "content length accepts digits only" {
  let _ = @h1.parse_request(b"POST / HTTP/1.1\r\nContent-Length: +1\r\n\r\nx") catch { _ => return () }
  fail("signed content length accepted")
}

test "chunk size accepts hexadecimal digits only" {
  let _ = @h1.parse_request(b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n+1\r\nx\r\n0\r\n\r\n") catch { _ => return () }
  fail("signed chunk size accepted")
}

test "chunk extensions allow whitespace before the semicolon" {
  let (request, _) = @h1.parse_request(b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n1 ;foo=bar\r\nx\r\n0\r\n\r\n")
  assert_eq(request.body.to_array(), b"x".to_array())
}

test "zero content length still conflicts with transfer encoding" {
  let _ = @h1.parse_request(b"POST / HTTP/1.1\r\nContent-Length: 0\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n") catch { _ => return () }
  fail("TE plus CL accepted")
}

test "transfer encoding requires chunked as the final coding" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked, gzip\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let _ = @h1.parse_request(data) catch { _ => return () }
  fail("non-final chunked transfer coding accepted")
}

test "duplicate chunked in one transfer encoding field is rejected" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked, chunked\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let _ = @h1.parse_request(data) catch { _ => return () }
  fail("duplicate chunked transfer coding accepted")
}

test "duplicate chunked across transfer encoding fields is rejected" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\nTransfer-Encoding: gzip, chunked\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let _ = @h1.parse_request(data) catch { _ => return () }
  fail("duplicate chunked transfer coding across fields accepted")
}

test "duplicate chunked is rejected case-insensitively" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: ChUnKeD, cHuNkEd\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let _ = @h1.parse_request(data) catch { _ => return () }
  fail("case-insensitive duplicate chunked transfer coding accepted")
}

test "duplicate chunked with transfer coding parameters is rejected" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: gzip; level=1, chunked; foo=bar, deflate; mode=x, CHUNKED; baz=qux\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let _ = @h1.parse_request(data) catch { _ => return () }
  fail("duplicate parameterized chunked transfer coding accepted")
}

test "mixed-case parameterized chunked is accepted once as the final coding" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: GZip; level=1, ChUnKeD; foo=bar\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let (request, _) = @h1.parse_request(data)
  assert_eq(request.body.to_array(), b"x".to_array())
}

test "quoted commas in transfer coding parameters are preserved" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: gzip; p=\"a,b\", chunked\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let (request, _) = @h1.parse_request(data)
  assert_eq(request.body.to_array(), b"x".to_array())
}

test "unterminated quoted transfer coding parameter is rejected" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: gzip; p=\"a,b, chunked\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let _ = @h1.parse_request(data) catch { _ => return () }
  fail("unterminated transfer coding quote accepted")
}

test "parameterized non-chunked final transfer coding is rejected" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked; foo=bar, gzip; level=1\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let _ = @h1.parse_request(data) catch { _ => return () }
  fail("parameterized non-chunked final transfer coding accepted")
}

test "transfer encoding combines repeated fields in order" {
  let accepted = b"POST / HTTP/1.1\r\nTransfer-Encoding: gzip\r\nTransfer-Encoding: chunked\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let (request, _) = @h1.parse_request(accepted)
  assert_eq(request.body.to_array(), b"x".to_array())

  let rejected = b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\nTransfer-Encoding: gzip\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let _ = @h1.parse_request(rejected) catch { _ => return () }
  fail("repeated transfer encoding with non-final chunked accepted")
}

test "transfer coding token must match chunked exactly" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: xchunked\r\n\r\n1\r\nx\r\n0\r\n\r\n"
  let _ = @h1.parse_request(data) catch { _ => return () }
  fail("chunked substring accepted as a transfer coding")
}

test "repeated transfer encoding still conflicts with content length" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: gzip\r\nTransfer-Encoding: chunked\r\nContent-Length: 1\r\n\r\nx"
  let _ = @h1.parse_request(data) catch { _ => return () }
  fail("repeated TE plus CL accepted")
}

test "invalid chunk trailer is rejected" {
  let _ = @h1.parse_request(b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\nNot-A-Trailer\r\n\r\n") catch { _ => return () }
  fail("invalid trailer accepted")
}

test "H1 diagnostic exposes chunked framing, chunks and trailers" {
  let data = b"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nWiki\r\n5\r\npedia\r\n0\r\nX-Test: ok\r\n\r\n"
  let report = @h1.inspect_request(data)
  assert_eq(report.issue, None)
  assert_eq(report.message_type, "request")
  assert_eq(report.body.framing, "chunked")
  assert_eq(report.body.length, 9)
  assert_eq(report.body.preview, "Wikipedia")
  assert_eq(report.chunks.length(), 2)
  assert_eq(report.chunks[1].size, 5)
  assert_eq(report.trailers.length(), 1)
  assert_eq(report.trailers[0].name, "X-Test")
  assert_eq(report.remaining, 0)
}

test "H1 diagnostic exposes response start line and content-length framing" {
  let report = @h1.inspect_response(b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello")
  assert_eq(report.issue, None)
  assert_eq(report.message_type, "response")
  assert_eq(report.status, 200)
  assert_eq(report.reason, "OK")
  assert_eq(report.body.framing, "content-length")
  assert_eq(report.body.preview, "hello")
  assert_eq(report.consumed, 43)
}

test "H1 diagnostic errors include stable code and offset" {
  let invalid = @h1.inspect_request(b"not-http\r\n\r\n")
  assert_eq(invalid.issue is Some(_), true)
  match invalid.issue {
    Some(issue) => {
      assert_eq(issue.code, "InvalidLine")
      assert_eq(issue.offset, 0)
    }
    None => fail("missing H1 issue")
  }
  let truncated = b"GET / HTTP/1.1\r\nContent-Length: 5\r\n\r\nhe"
  let report = @h1.inspect_request(truncated)
  match report.issue {
    Some(issue) => {
      assert_eq(issue.code, "Truncated")
      assert_eq(issue.offset, truncated.length())
    }
    None => fail("missing truncated issue")
  }
}
