fn[T] http_fail(message : String) -> T {
  println(message)
  abort(message)
}

test "204 304 and 1xx responses have no body" {
  let wire304 = b"HTTP/1.1 304 Not Modified\r\nContent-Length: 5\r\n\r\nNEXT"
  let (response, consumed) = @h1.parse_response(wire304) catch { error => http_fail(error.to_string()) }
  assert_eq(response.status, 304)
  assert_eq(response.body.length(), 0)
  assert_eq(wire304.length() - consumed, 4)

  let wire204 = b"HTTP/1.1 204 No Content\r\nContent-Length: 5\r\n\r\n"
  let (no_content, consumed204) = @h1.parse_response(wire204) catch { error => http_fail(error.to_string()) }
  assert_eq(no_content.status, 204)
  assert_eq(no_content.body.length(), 0)
  assert_eq(consumed204, wire204.length())

  let wire100 = b"HTTP/1.1 100 Continue\r\nContent-Length: 3\r\n\r\nBODY"
  let (informational, consumed100) = @h1.parse_response(wire100) catch { error => http_fail(error.to_string()) }
  assert_eq(informational.status, 100)
  assert_eq(informational.body.length(), 0)
  assert_eq(wire100.length() - consumed100, 4)
}

test "normal responses still parse Content-Length bodies" {
  let wire = b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nHELLO"
  let (response, consumed) = @h1.parse_response(wire) catch { error => http_fail(error.to_string()) }
  assert_eq(response.status, 200)
  assert_eq(response.body, b"HELLO")
  assert_eq(consumed, wire.length())
}
