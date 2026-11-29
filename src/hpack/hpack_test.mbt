test "HPACK decodes the RFC first request without Huffman" {
  let decoder = @hpack.Decoder::new(4096)
  let headers = @hpack.decode(decoder, b"\x82\x86\x84\x41\x0fwww.example.com")
  assert_eq(headers.length(), 4)
  assert_eq(headers[0].name, ":method")
  assert_eq(headers[0].value, "GET")
  assert_eq(headers[3].name, ":authority")
  assert_eq(headers[3].value, "www.example.com")
}

test "HPACK encoder and decoder roundtrip custom headers" {
  let encoder = @hpack.Encoder::new(4096)
  let decoder = @hpack.Decoder::new(4096)
  let headers : Array[@h1.Header] = [
    { name: ":method", value: "GET" },
    { name: "x-custom", value: "hello" },
  ]
  let encoded = @hpack.encode(encoder, headers)
  let decoded = @hpack.decode(decoder, encoded)
  assert_eq(decoded.length(), 2)
  assert_eq(decoded[1].name, "x-custom")
  assert_eq(decoded[1].value, "hello")
}

test "HPACK rejects truncated blocks" {
  let decoder = @hpack.Decoder::new(4096)
  let _ = @hpack.decode(decoder, b"\x41\x05ab") catch { _ => return () }
  fail("truncated HPACK accepted")
}
