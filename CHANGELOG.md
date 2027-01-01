# Changelog

## 0.3.0 — 2027-01-01

- H1: pipelined request/response parsing, chunked request/response encoding, persistent-connection decision.
- H2: PUSH_PROMISE server push and client handling (with CONTINUATION), GOAWAY graceful shutdown, SETTINGS send + ACK tracking.
- H2 flow control: `send_data_stream` frame splitting within windows and MAX_FRAME_SIZE; opt-in auto WINDOW_UPDATE.
- Added `h1-pipeline` and `h2-push` CLI commands; web diagnostics emit `PushPromise` events and reserved stream states.
- 64/64 wasm-target tests and Node smoke suites pass.

## 0.2.0 — 2027-01-01

- Initial public release under `NaIWaniubi/moonhttp`: protocol core, Apache-2.0 NOTICE compliance, current toolchain CI and WASI host shim.
