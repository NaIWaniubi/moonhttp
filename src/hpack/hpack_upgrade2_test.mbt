test "encoder table size update roundtrips through decoder" {
  let encoder = @hpack.Encoder::new(4096)
  let first = @hpack.encode(encoder, [{ name: "x-a", value: "1" }])
  assert_true(first.length() > 0)
  let update = @hpack.Encoder::set_table_size(encoder, 64)
  let second = @hpack.encode(encoder, [{ name: "x-b", value: "2" }, { name: "x-b", value: "2" }])
  let wire : Array[Byte] = []
  for byte in update.iter() { wire.push(byte) }
  for byte in second.iter() { wire.push(byte) }
  let decoder = @hpack.Decoder::new(4096)
  let events : Array[@hpack.HpackEvent] = []
  let headers = @hpack.decode(decoder, Bytes::from_array(wire[:])) catch { _ => [] }
  assert_eq(headers.length(), 2)
  let resized = @hpack.Decoder::new(4096)
  let diagnostic = @hpack.decode_diagnostic(resized, Bytes::from_array(wire[:]))
  assert_eq(diagnostic.issue, None)
  assert_eq(diagnostic.table_size, 64)
  assert_eq(diagnostic.dynamic_size, 36)
  assert_eq(diagnostic.dynamic_after.length(), 1)
  let mut saw_resize = false
  for event in diagnostic.events {
    if event.table_action == "resize" { saw_resize = true }
  }
  assert_true(saw_resize)
  let _ = events
}

test "table size update uses the HPACK 5-bit integer prefix" {
  let small = @hpack.encode_table_size_update(20)
  assert_eq(small.length(), 1)
  assert_eq(small[0].to_int(), 0x20 | 20)
  let larger = @hpack.encode_table_size_update(64)
  assert_eq(larger.length(), 2)
  assert_eq(larger[0].to_int(), 0x20 | 31)
  assert_eq(larger[1].to_int(), 33)
}
