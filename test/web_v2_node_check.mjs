import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { createRuntime } from "../web/runtime.mjs";
import { PRESETS } from "../web/app.mjs";

const module = await WebAssembly.compile(await readFile(new URL("../web/main.wasm", import.meta.url)));
const runtime = createRuntime(module);

function run(args) {
  const result = runtime.run(["moonhttp-web", ...args]);
  assert.equal(result.stderr, "");
  return JSON.parse(result.stdout);
}

test("旧 H1/H2 WASM 入口保持兼容", () => {
  const h1 = run(["h1", "474554202f20485454502f312e310d0a486f73743a20610d0a0d0a"]);
  assert.equal(h1.method, "GET");
  assert.equal(h1.target, "/");
  assert.equal(h1.consumed, 27);
  const h2 = run(["h2", "000006040000000000000300000001"]);
  assert.equal(h2.length, 1);
  assert.equal(h2[0].type, "SETTINGS");
  assert.equal(h2[0].length, 6);
});

test("H1 X-Ray 解析 chunked、trailer 与 consumed", () => {
  const report = run(["xray", "h1", PRESETS.chunked.hex]);
  assert.equal(report.protocol, "moonhttp-web-v2");
  assert.equal(report.ok, true);
  assert.equal(report.result.message_type, "request");
  assert.equal(report.result.framing, "chunked");
  assert.equal(report.result.body.preview, "Wikipedia");
  assert.equal(report.result.chunks.length, 2);
  assert.equal(report.result.trailers[0].name, "X-Trace");
  assert.equal(report.result.consumed, PRESETS.chunked.hex.length / 2);
  assert.equal(report.result.remaining, 0);
});

test("H1 X-Ray 自动识别响应与 content-length", () => {
  const report = run(["xray", "h1", PRESETS.h1Response.hex]);
  assert.equal(report.ok, true);
  assert.equal(report.result.message_type, "response");
  assert.equal(report.result.start_line.status, 200);
  assert.equal(report.result.framing, "content-length");
  assert.equal(report.result.body.preview, "hello");
});

test("H2 X-Ray 逐帧 trace 多帧状态与流控窗口", () => {
  const report = run(["xray", "h2", PRESETS.h2.hex]);
  assert.equal(report.ok, true);
  assert.equal(report.result.frame_count, 3);
  assert.equal(report.result.frames.map((frame) => frame.type).join(","), "SETTINGS,HEADERS,DATA");
  assert.equal(report.result.trace.length, 3);
  assert.equal(report.result.trace[1].after.streams[0].state, "open");
  assert.equal(report.result.trace[2].after.streams[0].state, "half-closed-remote");
  assert.equal(report.result.connection.recv_window, 65533);
  assert.equal(report.result.streams[0].recv_window, 65533);
});

test("HPACK X-Ray 解析动态表前后快照与表示事件", () => {
  const report = run(["xray", "hpack", PRESETS.hpack.hex]);
  assert.equal(report.ok, true);
  assert.equal(report.result.headers.length, 2);
  assert.equal(report.result.dynamic_before.length, 0);
  assert.equal(report.result.dynamic_after.length, 1);
  assert.equal(report.result.dynamic_after[0].index, 62);
  assert.equal(report.result.dynamic_after[0].size, 41);
  assert.deepEqual(report.result.events.map((event) => event.kind), ["literal", "indexed"]);
  assert.equal(report.result.events[1].table, "dynamic");
});

test("HPACK X-Ray 编码路径返回 Huffman 与动态表诊断", () => {
  const report = run(["xray", "hpack-encode", ":method=GET", "x-test=one"]);
  assert.equal(report.ok, true);
  assert.equal(report.kind, "hpack");
  assert.equal(report.result.operation, "encode");
  assert.match(report.result.encoded_hex, /^[0-9a-f]+$/);
  assert.equal(report.result.dynamic_after.length, 1);
  assert.equal(report.result.events[1].kind, "literal");
  assert.equal(report.result.events[1].name_huffman, true);
  assert.equal(report.result.events[1].value_huffman, true);
});

test("畸形输入返回统一错误模型与 offset", () => {
  const h1 = run(["xray", "h1", "0d0a"]);
  assert.equal(h1.ok, false);
  assert.equal(h1.error.domain, "h1");
  assert.equal(h1.error.code, "InvalidLine");
  assert.equal(h1.error.offset, 0);
  const h2 = run(["xray", "h2", "0000"]);
  assert.equal(h2.ok, false);
  assert.equal(h2.error.domain, "h2");
  assert.equal(h2.error.code, "Truncated");
  assert.equal(h2.error.offset, 0);
  const hpack = run(["xray", "hpack", "41056162"]);
  assert.equal(hpack.ok, false);
  assert.equal(hpack.error.domain, "hpack");
  assert.equal(hpack.error.code, "Truncated");
  assert.equal(hpack.error.offset, 4);
  const hex = run(["xray", "h1", "0"]);
  assert.equal(hex.ok, false);
  assert.equal(hex.error.domain, "input");
  assert.equal(hex.error.code, "InvalidHex");
});
