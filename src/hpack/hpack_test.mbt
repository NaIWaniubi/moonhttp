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

test "HPACK decodes RFC Huffman strings" {
  let decoder = @hpack.Decoder::new(4096)
  let block = Bytes::from_array(([
    0x82, 0x86, 0x84, 0x41, 0x8C, 0xF1, 0xE3, 0xC2, 0xE5, 0xF2, 0x3A, 0x6B, 0xA0, 0xAB, 0x90, 0xF4, 0xFF,
  ] : Array[Byte]))
  let headers = @hpack.decode(decoder, block)
  assert_eq(headers.length(), 4)
  assert_eq(headers[3].name, ":authority")
  assert_eq(headers[3].value, "www.example.com")
}

test "HPACK oversized entries clear the dynamic table" {
  let encoder = @hpack.Encoder::new(64)
  let decoder = @hpack.Decoder::new(64)
  let small : Array[@h1.Header] = [{ name: "x-small", value: "a" }]
  let large : Array[@h1.Header] = [{ name: "x-large", value: "abcdefghijklmnopqrstuvwxyz" }]
  let _ = @hpack.encode(encoder, small)
  let encoded_large = @hpack.encode(encoder, large)
  let _ = @hpack.decode(decoder, encoded_large)
  assert_eq(encoder.dynamic.length(), 0)
  assert_eq(decoder.dynamic.length(), 0)
}

test "HPACK rejects truncated blocks" {
  let decoder = @hpack.Decoder::new(4096)
  let _ = @hpack.decode(decoder, b"\x41\x05ab") catch { _ => return () }
  fail("truncated HPACK accepted")
}

test "HPACK rejects overflowing integer encodings without panic" {
  let decoder = @hpack.Decoder::new(4096)
  let _ = @hpack.decode(decoder, b"\x40\x7f\x80\x80\x80\x80\x08") catch { _ => return }
  fail("overflowing HPACK integer accepted")
}

test "HPACK diagnostic exposes dynamic table before and after" {
  let decoder = @hpack.Decoder::new(4096)
  let report = @hpack.decode_diagnostic(decoder, b"\x40\x06x-test\x03one\xbe")
  assert_eq(report.issue, None)
  assert_eq(report.headers.length(), 2)
  assert_eq(report.dynamic_before.length(), 0)
  assert_eq(report.dynamic_after.length(), 1)
  assert_eq(report.dynamic_after[0].index, 62)
  assert_eq(report.dynamic_after[0].size, 41)
  assert_eq(report.dynamic_size, 41)
  assert_eq(report.events.length(), 2)
  assert_eq(report.events[0].kind, "literal")
  assert_eq(report.events[0].incremental, true)
  assert_eq(report.events[1].kind, "indexed")
  assert_eq(report.events[1].table, "dynamic")
  assert_eq(report.events[1].table_index, 62)
}

test "HPACK encode diagnostic marks Huffman and table insertion" {
  let encoder = @hpack.Encoder::new(4096)
  let report = @hpack.encode_diagnostic(encoder, [{ name: "x-test", value: "one" }])
  assert_eq(report.issue, None)
  assert_eq(report.operation, "encode")
  assert_eq(report.events.length(), 1)
  assert_eq(report.events[0].kind, "literal")
  assert_eq(report.events[0].name_huffman, true)
  assert_eq(report.events[0].value_huffman, true)
  assert_eq(report.events[0].table_action, "insert")
  assert_eq(report.dynamic_after.length(), 1)
  assert_eq(report.dynamic_size, 41)
}

test "HPACK diagnostic errors include code and offset" {
  let decoder = @hpack.Decoder::new(4096)
  let data = b"\x41\x05ab"
  let report = @hpack.decode_diagnostic(decoder, data)
  match report.issue {
    Some(issue) => {
      assert_eq(issue.code, "Truncated")
      assert_eq(issue.offset, data.length())
    }
    None => fail("missing HPACK issue")
  }
}
