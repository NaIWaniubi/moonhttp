import { createRuntime } from "./runtime.mjs";
import { PRESETS, buildView, byteRows, normalizeHex, runXray } from "./app.mjs";

const $ = (selector) => document.querySelector(selector);
const protocol = $("#protocol");
const hexInput = $("#hex");
const status = $("#status");
const errorBox = $("#error");
const overview = $("#overview");
const timeline = $("#timeline");
const dynamic = $("#dynamic");
const bytes = $("#bytes");
const jsonView = $("#json");
const frameDetail = $("#frameDetail");
const connectionSnapshot = $("#connectionSnapshot");
const stepBar = $("#stepBar");
const frameStep = $("#frameStep");

let wasmModule = null;
let runtime = null;
let report = null;
let view = null;
let selectedFrame = 0;
let running = false;

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = String(text);
  return node;
}

function setTab(name) {
  document.querySelectorAll(".tab").forEach((tab) => {
    const active = tab.dataset.tab === name;
    tab.classList.toggle("active", active);
    tab.setAttribute("aria-selected", String(active));
  });
  document.querySelectorAll(".tab-panel").forEach((panel) => {
    panel.classList.toggle("active", panel.dataset.panel === name);
  });
}

function setMetric(index, label, value) {
  $(`#metric-${String.fromCharCode(96 + index)}-label`).textContent = label;
  $(`#metric-${String.fromCharCode(96 + index)}`).textContent = value === null || value === undefined ? "—" : String(value);
}

function renderMetrics() {
  if (!view) return;
  if (view.kind === "h1") {
    setMetric(1, "Framing", view.metrics.framing);
    setMetric(2, "Body 字节", view.metrics.bodyLength);
    setMetric(3, "Consumed", view.metrics.consumed);
    setMetric(4, "Remaining", view.metrics.remaining);
  } else if (view.kind === "h2") {
    setMetric(1, "帧数", view.metrics.frameCount);
    setMetric(2, "流数", view.metrics.streamCount);
    setMetric(3, "发送窗口", view.metrics.sendWindow);
    setMetric(4, "接收窗口", view.metrics.recvWindow);
  } else {
    setMetric(1, "操作", view.metrics.operation);
    setMetric(2, "Header 数", view.metrics.headerCount);
    setMetric(3, "表上限", view.metrics.tableSize);
    setMetric(4, "动态表字节", view.metrics.dynamicSize);
  }
}

function kv(items) {
  const grid = el("div", "kv");
  for (const [key, value] of items) {
    grid.append(el("span", "", key), el("span", "", value));
  }
  return grid;
}

function subcard(title, content) {
  const card = el("section", "subcard");
  const head = el("div", "subhead");
  head.append(el("span", "", title));
  card.append(head);
  if (content) card.append(content);
  return card;
}

function headerTable(headers) {
  if (!headers.length) return el("div", "empty", "没有 headers。");
  const wrap = el("div", "table-wrap");
  const table = el("table", "data-table");
  const thead = el("thead");
  const headRow = el("tr");
  headRow.append(el("th", "", "名称"), el("th", "", "值"));
  thead.append(headRow);
  const tbody = el("tbody");
  for (const header of headers) {
    const row = el("tr");
    row.append(el("td", "", header.name), el("td", "", header.value));
    tbody.append(row);
  }
  table.append(thead, tbody);
  wrap.append(table);
  return wrap;
}

function renderOverview() {
  overview.replaceChildren();
  if (!view || !view.ok) {
    overview.append(el("div", "empty", "等待核心解析结果。"));
    return;
  }
  if (view.kind === "h1") {
    const line = view.startLine ?? {};
    overview.append(subcard("Start line", kv([
      ["类型", view.messageType ?? "request"],
      ["方法 / 状态", line.method ?? line.status ?? "—"],
      ["目标 / 原因", line.target ?? line.reason ?? "—"],
      ["版本", line.version ?? "—"],
    ])));
    overview.append(subcard("Headers", headerTable(view.headers)));
    const body = el("div", "panel-stack");
    body.append(kv([
      ["Framing", view.framing],
      ["Body 长度", view.metrics.bodyLength],
      ["Preview", view.bodyPreview || "（空）"],
    ]));
    if (view.chunks.length) {
      const list = el("div", "frame-list");
      view.chunks.forEach((chunk, index) => {
        const row = el("div", "entry");
        row.append(el("b", "", `#${index} ${chunk.size} B `), el("span", "", chunk.preview || chunk.preview_hex || ""));
        list.append(row);
      });
      body.append(subcard("Chunks", list));
    }
    if (view.trailers.length) body.append(subcard("Trailers", headerTable(view.trailers)));
    overview.append(subcard("Body framing", body));
  } else if (view.kind === "h2") {
    const list = el("div", "frame-list");
    view.frames.forEach((frame, index) => {
      const row = el("button", "frame-row");
      row.type = "button";
      row.append(el("span", "", index), el("span", "", frame.type), el("span", "", `stream ${frame.stream_id} · ${frame.length} B · ${frame.payload_preview || frame.payload_hex || "—"}`), el("span", "", `@${frame.offset}`));
      row.addEventListener("click", () => selectFrame(index, true));
      list.append(row);
    });
    overview.append(subcard("帧序列", list.length ? list : el("div", "empty", "没有帧。")));
    overview.append(subcard("SETTINGS", view.settings.length ? kv(view.settings.map(([id, value]) => [`0x${id.toString(16)}`, value])) : el("div", "empty", "没有 SETTINGS。")));
  } else {
    overview.append(subcard("Decoded headers", headerTable(view.headersDecoded)));
    overview.append(subcard("编码结果", el("pre", "", view.encodedHex || "（空）")));
  }
}

function eventText(event) {
  if (event.detail) return event.detail;
  if (event.kind === "indexed") return `${event.table ?? "static"}[${event.table_index ?? event.index ?? "?"}] ${event.name}=${event.value}`;
  if (event.kind === "literal") return `${event.name}=${event.value}${event.huffman ? " · Huffman" : ""}`;
  return event.kind ?? "event";
}

function renderTimeline() {
  timeline.replaceChildren();
  if (!view || !view.ok) {
    timeline.append(el("div", "empty", "等待核心 trace。"));
    return;
  }
  if (view.kind === "h2") {
    stepBar.hidden = view.timeline.length === 0;
    frameStep.max = String(Math.max(0, view.timeline.length - 1));
    frameStep.value = String(selectedFrame);
    if (!view.timeline.length) {
      timeline.append(el("div", "empty", "没有 H2 trace 事件。"));
      return;
    }
    view.timeline.forEach((item, index) => {
      const row = el("div", `event${index === selectedFrame ? " selected" : ""}`);
      row.append(el("div", "event-kind", item.type));
      const detail = el("div", "event-detail");
      detail.append(el("div", "", `stream ${item.stream_id} · ${(item.events ?? []).map(eventText).join(" / ") || "无事件"}`));
      const after = item.after ?? {};
      detail.append(el("small", "", `窗口 ${after.send_window ?? "—"}/${after.recv_window ?? "—"} · 流 ${(after.streams ?? []).map((stream) => `${stream.id}:${stream.state}`).join(", ") || "—"}`));
      row.append(detail, el("span", "event-index", `#${index}`));
      row.addEventListener("click", () => selectFrame(index, false));
      timeline.append(row);
    });
  } else if (view.kind === "hpack") {
    stepBar.hidden = true;
    view.events.forEach((event, index) => {
      const row = el("div", "event");
      row.append(el("div", "event-kind", event.kind), el("div", "event-detail", eventText(event)), el("span", "event-index", `#${index}`));
      timeline.append(row);
    });
    if (!view.events.length) timeline.append(el("div", "empty", "没有 HPACK 表示事件。"));
  } else {
    stepBar.hidden = true;
    timeline.append(el("div", "narrative", "H1 是消息边界解析：查看总览中的 framing、chunks、trailers 与 consumed。"));
  }
}

function dynamicEntries(entries) {
  if (!entries.length) return el("div", "empty", "动态表为空。");
  const list = el("div", "panel-stack");
  entries.forEach((entry) => {
    const row = el("div", "entry");
    row.append(el("b", "", `#${entry.index} `), el("span", "", `${entry.name}=${entry.value} · ${entry.size} B`));
    list.append(row);
  });
  return list;
}

function renderDynamic() {
  dynamic.replaceChildren();
  if (!view || !view.ok) {
    dynamic.append(el("div", "empty", "等待核心快照。"));
    return;
  }
  if (view.kind === "hpack") {
    const grid = el("div", "dynamic-grid");
    grid.append(subcard("动态表 · 前", dynamicEntries(view.dynamicBefore)));
    grid.append(subcard("动态表 · 后", dynamicEntries(view.dynamicAfter)));
    dynamic.append(grid);
    dynamic.append(subcard("表示事件", view.events.length ? el("div", "event-list", ...view.events.map((event) => el("div", "event-chip", eventText(event)))) : el("div", "empty", "没有事件。")));
  } else if (view.kind === "h2") {
    dynamic.append(subcard("Streams", view.streams.length ? headerTable(view.streams.map((stream) => ({ name: `#${stream.id}`, value: `${stream.state} · send ${stream.send_window} / recv ${stream.recv_window}` }))) : el("div", "empty", "没有流。")));
  } else {
    dynamic.append(el("div", "empty", "H1 没有动态表；切换到 HPACK 预设查看。"));
  }
}

function renderBytes() {
  const rows = byteRows(view?.inputHex ?? "");
  bytes.replaceChildren();
  if (!rows.length) {
    bytes.textContent = "等待字节输入。";
    return;
  }
  for (const row of rows) {
    const line = el("div", "byte-row");
    line.append(el("span", "byte-offset", row.offset.toString(16).padStart(4, "0")), el("span", "byte-hex", row.hex), el("span", "byte-ascii", row.ascii));
    bytes.append(line);
  }
}

function renderProbe() {
  $("#probe-index").textContent = view?.kind === "h2" && view.frames.length ? `${selectedFrame + 1}/${view.frames.length}` : "—";
  frameDetail.replaceChildren();
  connectionSnapshot.replaceChildren();
  $("#connection-state").textContent = view?.connection?.state ?? "—";
  if (!view || !view.ok) return;
  if (view.kind === "h2") {
    const frame = view.frames[selectedFrame];
    const trace = view.timeline[selectedFrame];
    if (frame) {
      frameDetail.append(kv([
        ["Type", frame.type],
        ["Flags", `0x${frame.flags.toString(16).padStart(2, "0")}`],
        ["Stream", frame.stream_id],
        ["Length", frame.length],
        ["Offset", frame.offset],
        ["Payload", frame.payload_preview || frame.payload_hex || "（空）"],
      ]));
    }
    const snapshot = trace?.after ?? view.connection;
    if (snapshot) {
      connectionSnapshot.append(kv([
        ["Connection", snapshot.state ?? snapshot.connection ?? "—"],
        ["Send window", snapshot.send_window ?? "—"],
        ["Recv window", snapshot.recv_window ?? "—"],
        ["Streams", (snapshot.streams ?? view.streams).map((stream) => `${stream.id}:${stream.state}`).join(", ") || "—"],
      ]));
    }
  } else if (view.kind === "h1") {
    frameDetail.append(kv([
      ["Framing", view.framing],
      ["Consumed", view.metrics.consumed],
      ["Remaining", view.metrics.remaining],
      ["Body", view.bodyPreview || "（空）"],
    ]));
  } else {
    frameDetail.append(kv([
      ["Operation", view.metrics.operation],
      ["Table size", view.tableSize],
      ["Dynamic size", view.dynamicSize],
      ["Events", view.events.length],
    ]));
  }
}

function renderAll() {
  errorBox.replaceChildren();
  if (!view) return;
  status.textContent = view.status;
  if (!view.ok) {
    const box = el("div", "error");
    const offset = view.error?.offset === undefined ? "" : ` @ offset ${view.error.offset}`;
    box.textContent = `${view.error?.code ?? "Error"}: ${view.error?.message ?? "解析失败"}${offset}`;
    errorBox.append(box);
  }
  renderMetrics();
  renderOverview();
  renderTimeline();
  renderDynamic();
  renderBytes();
  renderProbe();
  jsonView.textContent = JSON.stringify(report, null, 2);
}

function selectFrame(index, switchTab) {
  if (!view || view.kind !== "h2" || !view.frames.length) return;
  selectedFrame = Math.max(0, Math.min(index, view.frames.length - 1));
  frameStep.value = String(selectedFrame);
  document.querySelectorAll(".frame-row").forEach((row, rowIndex) => row.classList.toggle("selected", rowIndex === selectedFrame));
  renderTimeline();
  renderProbe();
  if (switchTab) setTab("timeline");
}

function applyPreset(name) {
  const preset = PRESETS[name];
  if (!preset) return;
  protocol.value = preset.kind;
  hexInput.value = preset.hex.replace(/(.{32})/g, "$1\n").trim();
  $("#hpackEncodeWrap").hidden = preset.kind !== "hpack";
}

async function ensureRuntime() {
  if (runtime) return runtime;
  wasmModule ??= await WebAssembly.compile(await (await fetch("./main.wasm")).arrayBuffer());
  runtime = createRuntime(wasmModule);
  return runtime;
}

async function run(encode = false) {
  if (running) return;
  running = true;
  document.body.classList.add("running");
  $("#run").disabled = true;
  status.textContent = "执行中";
  await new Promise((resolve) => setTimeout(resolve, 20));
  try {
    const core = await ensureRuntime();
    const kind = encode ? "hpack-encode" : protocol.value;
    const extraArgs = encode ? $("#hpackEncode").value.split(/\r?\n/).map((line) => line.trim()).filter(Boolean) : [];
    const inputHex = encode ? "" : normalizeHex(hexInput.value);
    report = runXray(core, kind, inputHex, extraArgs);
    view = buildView(report);
    selectedFrame = 0;
    renderAll();
  } catch (error) {
    report = null;
    view = null;
    status.textContent = "错误";
    errorBox.replaceChildren(el("div", "error", String(error)));
    overview.replaceChildren(el("div", "empty", "核心调用失败。"));
    timeline.replaceChildren();
    dynamic.replaceChildren();
    bytes.textContent = "";
    jsonView.textContent = "";
    frameDetail.replaceChildren();
    connectionSnapshot.replaceChildren();
  } finally {
    running = false;
    document.body.classList.remove("running");
    $("#run").disabled = false;
  }
}

protocol.addEventListener("change", () => {
  $("#hpackEncodeWrap").hidden = protocol.value !== "hpack";
});
document.querySelectorAll("[data-preset]").forEach((button) => button.addEventListener("click", () => applyPreset(button.dataset.preset)));
document.querySelectorAll(".tab").forEach((tab) => tab.addEventListener("click", () => setTab(tab.dataset.tab)));
$("#run").addEventListener("click", () => run(false));
$("#encodeHpack").addEventListener("click", () => run(true));
$("#prevFrame").addEventListener("click", () => selectFrame(selectedFrame - 1, false));
$("#nextFrame").addEventListener("click", () => selectFrame(selectedFrame + 1, false));
frameStep.addEventListener("input", () => selectFrame(Number(frameStep.value), false));
$("#reset").addEventListener("click", () => {
  report = null;
  view = null;
  selectedFrame = 0;
  status.textContent = "就绪";
  errorBox.replaceChildren();
  overview.replaceChildren(el("div", "empty", "等待核心解析结果。"));
  timeline.replaceChildren(el("div", "empty", "等待核心 trace。"));
  dynamic.replaceChildren(el("div", "empty", "等待核心快照。"));
  bytes.textContent = "等待字节输入。";
  jsonView.textContent = "";
  frameDetail.replaceChildren(el("div", "empty", "运行 H2 多帧预设后可逐帧查看。"));
  connectionSnapshot.replaceChildren(el("div", "empty", "等待核心快照。"));
  $("#connection-state").textContent = "—";
  $("#probe-index").textContent = "—";
  stepBar.hidden = true;
  for (let index = 1; index <= 4; index += 1) setMetric(index, "指标", "—");
  applyPreset("h2");
  setTab("overview");
});
document.addEventListener("keydown", (event) => {
  if ((event.ctrlKey || event.metaKey) && event.key === "Enter") {
    event.preventDefault();
    run(false);
  }
});

applyPreset("h2");
renderBytes();
