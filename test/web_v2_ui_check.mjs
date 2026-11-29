import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { PROTOCOL, PRESETS, buildView, runXray } from "../web/app.mjs";

const h1Chunked = {
  protocol: PROTOCOL,
  kind: "h1",
  ok: true,
  input_hex: PRESETS.chunked.hex,
  result: {
    message_type: "request",
    start_line: { method: "POST", target: "/upload", version: "HTTP/1.1" },
    headers: [
      { name: "Host", value: "example.com" },
      { name: "Transfer-Encoding", value: "chunked" },
    ],
    framing: "chunked",
    body: { length: 9, preview: "Wikipedia", preview_hex: "57696b697065646961" },
    chunks: [
      { size: 4, preview: "Wiki", preview_hex: "57696b69" },
      { size: 5, preview: "pedia", preview_hex: "7065646961" },
    ],
    trailers: [{ name: "X-Trace", value: "moon" }],
    consumed: PRESETS.chunked.hex.length / 2,
    remaining: 0,
  },
  error: null,
};

const h2Frames = {
  protocol: PROTOCOL,
  kind: "h2",
  ok: true,
  input_hex: PRESETS.h2.hex,
  result: {
    frame_count: 3,
    frames: [
      { index: 0, offset: 0, type: "SETTINGS", flags: 0, stream_id: 0, length: 0, payload_preview: "", payload_hex: "" },
      { index: 1, offset: 9, type: "HEADERS", flags: 4, stream_id: 1, length: 2, payload_preview: "8286", payload_hex: "8286" },
      { index: 2, offset: 20, type: "DATA", flags: 1, stream_id: 1, length: 2, payload_preview: "ok", payload_hex: "6f6b" },
    ],
    trace: [
      { index: 0, type: "SETTINGS", stream_id: 0, events: [], before: { connection: "open", send_window: 65535, recv_window: 65535, streams: [] }, after: { connection: "open", send_window: 65535, recv_window: 65535, streams: [] } },
      { index: 1, type: "HEADERS", stream_id: 1, events: [{ kind: "headers", detail: ":method=GET; :path=/" }], before: { connection: "open", send_window: 65535, recv_window: 65535, streams: [] }, after: { connection: "open", send_window: 65535, recv_window: 65535, streams: [{ id: 1, state: "open", send_window: 65535, recv_window: 65535 }] } },
      { index: 2, type: "DATA", stream_id: 1, events: [{ kind: "data", detail: "2 bytes" }], before: { connection: "open", send_window: 65535, recv_window: 65535, streams: [{ id: 1, state: "open", send_window: 65535, recv_window: 65535 }] }, after: { connection: "open", send_window: 65533, recv_window: 65533, streams: [{ id: 1, state: "half-closed-remote", send_window: 65535, recv_window: 65533 }] } },
    ],
    settings: [],
    connection: { state: "open", send_window: 65535, recv_window: 65533 },
    streams: [{ id: 1, state: "half-closed-remote", send_window: 65535, recv_window: 65533 }],
  },
  error: null,
};

const hpackDynamic = {
  protocol: PROTOCOL,
  kind: "hpack",
  ok: true,
  input_hex: PRESETS.hpack.hex,
  result: {
    operation: "decode",
    headers: [
      { name: "x-test", value: "one" },
      { name: "x-test", value: "one" },
    ],
    encoded_hex: PRESETS.hpack.hex,
    table_size: 4096,
    dynamic_size: 41,
    dynamic_before: [],
    dynamic_after: [{ index: 62, name: "x-test", value: "one", size: 41 }],
    events: [
      { index: 0, kind: "literal", indexed_name: false, huffman: false, name: "x-test", value: "one" },
      { index: 1, kind: "indexed", table: "dynamic", table_index: 62, name: "x-test", value: "one", huffman: false },
    ],
  },
  error: null,
};

test("旧协议入口保持兼容，新 X-Ray 信封使用 v2 协议", async () => {
  const runtime = { run(argv) { return { stdout: JSON.stringify(h1Chunked), stderr: "", exitCode: 0 }; } };
  const report = runXray(runtime, "h1", PRESETS.chunked.hex);
  assert.equal(report.protocol, "moonhttp-web-v2");
  assert.equal(report.kind, "h1");
  const source = await readFile(new URL("../src/web/main.mbt", import.meta.url), "utf8");
  assert.match(source, /args\[1\] == "h1"/);
  assert.match(source, /args\[1\] == "h2"/);
});

test("H1 chunked 视图展示分块、尾部与 body preview", () => {
  const view = buildView(h1Chunked);
  assert.equal(view.metrics.framing, "chunked");
  assert.equal(view.metrics.bodyLength, 9);
  assert.equal(view.chunks.length, 2);
  assert.equal(view.trailers[0].name, "X-Trace");
  assert.equal(view.bodyPreview, "Wikipedia");
});

test("H2 多帧视图保留逐帧 trace、流状态与窗口", () => {
  const view = buildView(h2Frames);
  assert.equal(view.frames.length, 3);
  assert.equal(view.timeline.length, 3);
  assert.equal(view.streams[0].state, "half-closed-remote");
  assert.equal(view.connection.recv_window, 65533);
  assert.equal(view.timeline[2].after.streams[0].recv_window, 65533);
});

test("HPACK 动态表视图展示前后快照与 indexed/literal 事件", () => {
  const view = buildView(hpackDynamic);
  assert.equal(view.dynamicBefore.length, 0);
  assert.equal(view.dynamicAfter.length, 1);
  assert.equal(view.dynamicAfter[0].index, 62);
  assert.deepEqual(view.events.map((event) => event.kind), ["literal", "indexed"]);
  assert.equal(view.tableSize, 4096);
});

test("HPACK 编码路径不插入空 hex 参数", () => {
  let captured = null;
  const runtime = {
    run(argv) {
      captured = argv;
      return { stdout: JSON.stringify({ protocol: PROTOCOL, kind: "hpack" }), stderr: "", exitCode: 0 };
    },
  };
  runXray(runtime, "hpack-encode", "", [":method=GET", "x-test=one"]);
  assert.deepEqual(captured, [
    "moonhttp-web",
    "xray",
    "hpack-encode",
    ":method=GET",
    "x-test=one",
  ]);
});

test("畸形输入错误模型保留 code、message 与 offset", () => {
  const report = {
    protocol: PROTOCOL,
    kind: "h1",
    ok: false,
    input_hex: "0d0a",
    result: null,
    error: { domain: "h1", code: "InvalidLine", message: "invalid HTTP start line", offset: 0 },
  };
  const view = buildView(report);
  assert.equal(view.ok, false);
  assert.equal(view.error.code, "InvalidLine");
  assert.equal(view.error.offset, 0);
  assert.match(view.status, /失败/);
});

test("中文实验室具备真实预设、可访问焦点与 reduced-motion", async () => {
  for (const name of ["h1Request", "h1Response", "chunked", "h2", "hpack"]) {
    assert.ok(PRESETS[name], `缺少预设 ${name}`);
    assert.match(PRESETS[name].hex, /^[0-9a-f]+$/i);
    assert.equal(PRESETS[name].hex.length % 2, 0);
  }
  const html = await readFile(new URL("../web/index.html", import.meta.url), "utf8");
  assert.match(html, /lang="zh-CN"/);
  assert.match(html, /prefers-reduced-motion/);
  assert.match(html, /:focus-visible/);
  assert.match(html, /aria-live/);
  assert.doesNotMatch(html, /https?:\/\//);
  assert.match(html, /max-width:\s*100%/);
});
