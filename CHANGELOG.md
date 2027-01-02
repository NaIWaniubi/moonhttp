# Changelog

## 0.4.0 — 2027-01-02

- Added HTTP/2 send APIs: `send_headers` (CONTINUATION split), `send_request`, `send_response`.
- Aligned SETTINGS identifiers with RFC 7540 (1/2/3/4/5/6); enforced `MAX_CONCURRENT_STREAMS` with `H2Error::Refused`.
- Added HPACK dynamic table size update encoding (`encode_table_size_update`, `Encoder::set_table_size`).
- HTTP/1.x: 1xx/204/304 responses now carry no body and consume up to the end of headers.
- Added `h2-exchange` CLI command; removed the external attribution URL from `web/index.html` footer to keep the offline UI contract.
- 72/72 wasm-target tests and all Node smoke/contract suites pass.

## 0.3.0 — 2027-01-01

- H1: pipelined request/response parsing, chunked request/response encoding, persistent-connection decision.
- H2: PUSH_PROMISE server push and client handling (with CONTINUATION), GOAWAY graceful shutdown, SETTINGS send + ACK tracking.
- H2 flow control: `send_data_stream` frame splitting within windows and MAX_FRAME_SIZE; opt-in auto WINDOW_UPDATE.
- Added `h1-pipeline` and `h2-push` CLI commands; web diagnostics emit `PushPromise` events and reserved stream states.
- 64/64 wasm-target tests and Node smoke suites pass.

## 0.2.0 — 2027-01-01

- Initial public release under `NaIWaniubi/moonhttp`: protocol core, Apache-2.0 NOTICE compliance, current toolchain CI and WASI host shim.
