export const PROTOCOL = "moonhttp-web-v2";

export const PRESETS = {
  h1Request: {
    label: "H1 请求",
    kind: "h1",
    hex: "474554202f64656d6f20485454502f312e310d0a486f73743a206578616d706c652e636f6d0d0a4163636570743a202a2f2a0d0a0d0a",
  },
  h1Response: {
    label: "H1 响应",
    kind: "h1",
    hex: "485454502f312e3120323030204f4b0d0a436f6e74656e742d547970653a20746578742f706c61696e0d0a436f6e74656e742d4c656e6774683a20350d0a0d0a68656c6c6f",
  },
  chunked: {
    label: "H1 chunked",
    kind: "h1",
    hex: "504f5354202f75706c6f616420485454502f312e310d0a486f73743a206578616d706c652e636f6d0d0a5472616e736665722d456e636f64696e673a206368756e6b65640d0a0d0a340d0a57696b690d0a350d0a70656469610d0a300d0a582d54726163653a206d6f6f6e0d0a0d0a",
  },
  h2: {
    label: "H2 多帧",
    kind: "h2",
    hex: "00000004000000000000000201040000000182860000020001000000016f6b",
  },
  hpack: {
    label: "HPACK 动态表",
    kind: "hpack",
    hex: "4006782d74657374036f6e65be",
  },
};

export function normalizeHex(input) {
  return String(input ?? "").trim().replace(/\s+/g, "");
}

export function runXray(runtime, kind, hex, extraArgs = []) {
  const argv = ["moonhttp-web", "xray", kind];
  if (kind !== "hpack-encode") argv.push(normalizeHex(hex));
  argv.push(...extraArgs);
  const result = runtime.run(argv);
  if (result.stderr) throw new Error(result.stderr);
  const report = JSON.parse(result.stdout);
  if (report.protocol !== PROTOCOL) {
    throw new Error(`核心协议不匹配：期望 ${PROTOCOL}，实际 ${report.protocol ?? "unknown"}`);
  }
  return report;
}

export function buildView(report) {
  const result = report.result ?? {};
  const view = {
    protocol: report.protocol,
    kind: report.kind,
    ok: report.ok === true,
    status: report.ok === true ? "解析成功" : "解析失败",
    error: report.error ?? null,
    inputHex: report.input_hex ?? "",
    metrics: {},
    startLine: null,
    messageType: null,
    headers: [],
    framing: null,
    bodyPreview: "",
    bodyHex: "",
    chunks: [],
    trailers: [],
    frames: [],
    timeline: [],
    settings: [],
    streams: [],
    connection: null,
    headersDecoded: [],
    encodedHex: "",
    tableSize: null,
    dynamicSize: null,
    dynamicBefore: [],
    dynamicAfter: [],
    events: [],
  };

  if (!view.ok) return view;

  if (report.kind === "h1") {
    view.startLine = result.start_line ?? null;
    view.messageType = result.message_type ?? null;
    view.headers = result.headers ?? [];
    view.framing = result.framing ?? "none";
    view.bodyPreview = result.body?.preview ?? "";
    view.bodyHex = result.body?.preview_hex ?? "";
    view.chunks = result.chunks ?? [];
    view.trailers = result.trailers ?? [];
    view.metrics = {
      framing: view.framing,
      bodyLength: result.body?.length ?? 0,
      consumed: result.consumed ?? 0,
      remaining: result.remaining ?? 0,
    };
  } else if (report.kind === "h2") {
    view.frames = result.frames ?? [];
    view.timeline = result.trace ?? [];
    view.settings = result.settings ?? [];
    view.streams = result.streams ?? [];
    view.connection = result.connection ?? null;
    view.metrics = {
      frameCount: result.frame_count ?? view.frames.length,
      streamCount: view.streams.length,
      sendWindow: view.connection?.send_window ?? null,
      recvWindow: view.connection?.recv_window ?? null,
    };
  } else if (report.kind === "hpack") {
    view.headersDecoded = result.headers ?? [];
    view.encodedHex = result.encoded_hex ?? "";
    view.tableSize = result.table_size ?? null;
    view.dynamicSize = result.dynamic_size ?? null;
    view.dynamicBefore = result.dynamic_before ?? [];
    view.dynamicAfter = result.dynamic_after ?? [];
    view.events = result.events ?? [];
    view.metrics = {
      operation: result.operation ?? "decode",
      headerCount: view.headersDecoded.length,
      tableSize: view.tableSize,
      dynamicSize: view.dynamicSize,
      eventCount: view.events.length,
    };
  }

  return view;
}

export function byteRows(hex, perRow = 16) {
  const clean = normalizeHex(hex);
  const rows = [];
  for (let offset = 0; offset < clean.length; offset += perRow * 2) {
    const slice = clean.slice(offset, offset + perRow * 2);
    const bytes = slice.match(/.{2}/g) ?? [];
    const ascii = bytes.map((value) => {
      const code = Number.parseInt(value, 16);
      return code >= 0x20 && code <= 0x7e ? String.fromCharCode(code) : ".";
    }).join("");
    rows.push({ offset: offset / 2, hex: bytes.join(" "), ascii });
  }
  return rows;
}
