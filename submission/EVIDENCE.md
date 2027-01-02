# MoonHTTP evidence

## 0.4.0 迭代升级（2027-01-02）

Toolchain: MoonBit 0.1.20261218 (6ec65ea 2026-12-18), Windows, wasm target（本地无可用 C 编译器；native 由 CI 双平台验证）。

| Gate | Command | Result |
|---|---|---|
| Check | `moon check` | passed (0 errors) |
| Tests (wasm target) | `moon test --target wasm -j 1` | **72/72 passed**（新增 `src/h1/h1_upgrade2_test.mbt` 2 条、`src/h2/h2_upgrade2_test.mbt` 4 条、`src/hpack/hpack_upgrade2_test.mbt` 2 条） |
| WASM build | `bash web/build.sh` | passed, 106,934 bytes，NOTICE 已内嵌，`scripts/check_notice.py` 通过 |
| WASM smoke | `node test/web_node_check.mjs` | passed |
| v2 WASM 核心契约 | `node test/web_v2_node_check.mjs` | 7/7 passed |
| v2 UI 契约 | `node test/web_v2_ui_check.mjs` | 7/7 passed |

升级内容：
- H2：`Connection::send_headers`（CONTINUATION 拆分 + END_STREAM）、`send_request`、`send_response`；`H2Error::Refused`。
- SETTINGS：按 RFC 7540 修正标识映射（1 HEADER_TABLE_SIZE、3 MAX_CONCURRENT_STREAMS、5 MAX_FRAME_SIZE），`open_stream` 强制并发上限，`send_settings` 同步校验。
- HPACK：`encode_table_size_update`、`Encoder::set_table_size`（`max_table_size` 可变并裁剪动态表）；Decoder 解码生成 `table-size` 事件。
- H1：`parse_response` 对 1xx/204/304 返回空 body，consumed 停在头结束处。
- CLI：`h2-exchange [PATH] [BODY]` 演示客户端请求 → 服务端处理 → 服务端响应 → 客户端事件的完整往返。
- 修正:web/index.html 页脚归属文本不再包含外链 URL，满足离线 UI 契约测试。

## 0.3.0 迭代升级（2027-01-01）

Toolchain: MoonBit 0.1.20261218 (6ec65ea 2026-12-18), Windows, wasm target（本地无可用 C 编译器；native 由 CI 双平台验证）。

| Gate | Command | Result |
|---|---|---|
| Check | `moon check` | passed (26 upstream deprecation warnings, 0 errors) |
| Tests (wasm target) | `moon test --target wasm -j 1` | **64/64 passed**（新增 `src/h1/h1_upgrade_test.mbt` 5 条 + `src/h2/h2_upgrade_test.mbt` 7 条） |
| WASM build | `bash web/build.sh` | passed, 106,666 bytes，NOTICE 已内嵌，`scripts/check_notice.py` 通过 |
| WASM smoke | `node test/web_node_check.mjs` | passed |
| v2 WASM 核心契约 | `node test/web_v2_node_check.mjs` | passed |
| v2 UI 契约 | `node test/web_v2_ui_check.mjs` | passed |

升级内容：
- H1：`parse_request_pipeline`/`parse_response_pipeline`、`encode_request_chunked`/`encode_response_chunked`、`keep_alive`。
- H2：`StreamState::ReservedLocal/ReservedRemote`、`Event::PushPromise`、`Connection::push_promise`（含 CONTINUATION 拆分与接收）、`Connection::goaway`、`Connection::send_settings` + `pending_settings_acks`、`Connection::send_data_stream`、`Connection::enable_auto_window_update`。
- CLI：`h1-pipeline FILE [--response]`、`h2-push [PATH]`。
- Web 诊断：`PushPromise` 事件与 reserved 流状态序列化。

Date: 2026-11-29. Toolchain: MoonBit 0.1.20261023 (3778465), Windows 10.0.22631 x64, Node 24.22.1.

| Gate | Command | Result |
|---|---|---|
| Check | `moon check --deny-warn` | passed |
| Tests | `moon test -j 1` | 32/32 passed |
| Native | `moon build --target native --release cmd/main` | passed |
| WASM | `bash web/build.sh` | passed, 107,876 bytes |
| WASM smoke | `node test/web_node_check.mjs` | H1 GET / and H2 SETTINGS passed |
| v2 Node contracts | `node --test test/web_v2_ui_check.mjs test/web_v2_node_check.mjs` | 14/14 passed |
| Browser X-Ray | `python -I test/web_ui_smoke.py` | H2 3 frames/1 stream; HPACK dynamic table; mobile overflow 0 |
| Browser demo | local HTTP + real browser click | `web-demo.png` captured; H2 SETTINGS rendered from WASM |
| HPACK cross-check | `python -I scripts/crosscheck.py` | Python ↔ MoonBit, Huffman/raw/Never-Indexed/table-size update passed |
| H2 frame cross-check | hyperframe → MoonHTTP | SETTINGS/DATA/PING/WINDOW_UPDATE passed |
| H1 response cross-check | Python `http.client` → MoonHTTP | status/reason/body/consumed passed |
| Mutation smoke | 200 random byte strings × H1/H2/HPACK | no panic; expected protocol errors only |
| Clean clone | new `git clone --no-hardlinks`, then check/test/native/wasm/node/crosscheck | passed using cached `moonbitlang/x@0.5.6` |
| Benchmark | 64 streams × 1 MiB, 7 runs | 4,096 frames/run; median 189,899.5 frames/s |

Raw logs are under `submission/evidence/`: `check.log`, `test.log`, `native.log`, `wasm.log`, `web-node.log`, `crosscheck.log`, `clean-clone.log`, and `bench.json`.

## Environment limitations recorded honestly

- `moon update` in the clean clone failed because `https://mooncakes.io/git/index/` returned a TLS handshake error. The failure was reproduced through the configured proxy and direct connection after switching the Clash node. The clean-clone gate therefore ran `moon check` directly, which used the existing local registry cache (`Using cached moonbitlang/x@0.5.6`).
- The installed curl 8.21.0 build does not advertise HTTP/2 support, and `h2spec` is not installed. No h2spec or curl-HTTP/2 pass is claimed. External evidence uses python-hpack 4.1.0, hyperframe 6.1.0, Python `http.client`, RFC vectors, and mutation tests.
- TLS, TCP socket serving, server push, and automatic WINDOW_UPDATE policy are outside v1, as documented in `README.md` and `INTERFACES.md`.

## 独立审查整改

- HPACK 整数改用 Int64 累加并限制到 Int 范围，字符串长度使用剩余字节数比较，避免溢出后切片 panic。
- 回归：`40 7f 80 80 80 80 08` 返回 HpackError，总测试 22/22。

## 最终总验收（2026-11-30）

- 审查修复后重新执行串行 `check --deny-warn`、`test -j 1`、native release、WASM 与 CLI help，全部通过。
- 外部对拍与专项回归重新执行通过。
- 使用新的 `git clone --no-hardlinks` 从最终提交重新构建，`moon update`、check、test、native、WASM 与 smoke 全部通过。
- 原始日志：`evidence/final-gates.log`、`evidence/final-external.log`、`evidence/final-clean-clone.log`。

## X-Ray v2 Builder 证据（2026-11-30）

本轮 builder 只修改 `moonhttp/`，未运行 `moon build/check/test`，未提交 git。新增 H1/HPACK/H2 诊断 API、`moonhttp-web-v2` 信封、中文响应式实验室与 Node 契约。

### 已执行：Node UI 契约红 → 绿

红灯（`web/app.mjs` 尚不存在）：

```text
Error [ERR_MODULE_NOT_FOUND]: Cannot find module '...\moonhttp\web\app.mjs'
tests 1 / pass 0 / fail 1 / skipped 0
```

绿灯：

```text
✔ 旧协议入口保持兼容，新 X-Ray 信封使用 v2 协议
✔ H1 chunked 视图展示分块、尾部与 body preview
✔ H2 多帧视图保留逐帧 trace、流状态与窗口
✔ HPACK 动态表视图展示前后快照与 indexed/literal 事件
✔ 畸形输入错误模型保留 code、message 与 offset
✔ 中文实验室具备真实预设、可访问焦点与 reduced-motion
ℹ tests 6 / pass 6 / fail 0 / skipped 0
```

命令：`node --test test/web_v2_ui_check.mjs`。

### 已执行：WASM 核心契约红灯（旧产物）

`web/main.wasm` 仍是 v1 产物，因此新 X-Ray 用例在当前构建产物上失败；这是预期红灯，不记为通过。

```text
✔ 旧 H1/H2 WASM 入口保持兼容
✖ H1 X-Ray 解析 chunked、trailer 与 consumed
✖ H1 X-Ray 自动识别响应与 content-length
✖ H2 X-Ray 逐帧 trace 多帧状态与流控窗口
✖ HPACK X-Ray 解析动态表前后快照与表示事件
✖ HPACK X-Ray 编码路径返回 Huffman 与动态表诊断
✖ 畸形输入返回统一错误模型与 offset
ℹ tests 7 / pass 1 / fail 6 / skipped 0
```

命令：`node --test test/web_v2_node_check.mjs`。

### 静态检查

- `git -c core.whitespace=cr-at-eol diff --check`：通过。
- `node --check web/app.mjs`、`web/main.mjs`、两个 v2 Node 契约：通过。
- 新增 MoonBit 源码静态扫描未发现 `Result`/`Ok`/`Err` 误用或小写 `int` 字段；这不替代 MoonBit 编译器检查。

### 主线程必须串行执行

```bash
moon check --deny-warn
moon test -j 1
moon build --target native --release cmd/main
bash web/build.sh
node test/web_node_check.mjs
node test/web_v2_ui_check.mjs
node test/web_v2_node_check.mjs
python3 -I scripts/crosscheck.py
```

只有上述命令实际退出码为 0 后，才能把 v2 MoonBit 核心与 WASM 契约标记为通过。浏览器视觉/移动端/焦点/reduced-motion 尚未由本轮 builder 真实运行，不得宣称浏览器验收通过。

## 主线程最终验收（2026-11-30）

- `moon check --deny-warn` 通过；`moon test -j 1` 32/32 通过。
- native release 与 WASM 构建通过，staged `web/main.wasm` 107,876 字节。
- Node：旧协议 smoke、v2 UI 6/6、v2 核心 8/8，合计 14/14 通过。
- 外部对拍：HPACK 双向、H2 帧、H1 response、mutation smoke 5/5 组通过。
- 真实浏览器：H2 3 帧/1 流/3 个时间线事件，单步到 2/3；HPACK 动态表显示 `x-test=one`；移动端溢出 0，控制台错误 0。
- 修复：H2 `trace_frames` 方法调用与接口元数据、H2 预设 END_STREAM 标志、测试状态期望；HPACK 未使用 `mut` 警告。
- 原始证据：`evidence/protocol-xray-browser.json`、`protocol-xray-desktop.png`、`protocol-xray-mobile.png`。
- 最终提交 clean clone：update/check/test 32/32/native/WASM/Node 14/14/crosscheck 5/5 全部通过。

## 最终 critic 整改（2026-11-30）

- HTTP/2 DATA 仅允许 `Open` / `HalfClosedLocal`，拒绝 `HalfClosedRemote` / `Closed`；修正原有错误 fixture。
- SETTINGS 值按 `UInt32` 读取，严格校验 `MAX_FRAME_SIZE`、`ENABLE_PUSH`、`INITIAL_WINDOW_SIZE`，完整保留其他 u32 设置范围。
- Transfer-Encoding 合并重复字段并按 coding token 解析，仅接受最终 coding 为 `chunked`；TE+CL 仍拒绝。
- 浏览器 HPACK 编码路径不再插入空 hex 参数。
- 主线程串行复验：check 通过；MoonBit 39/39；native/WASM 109,149 字节；Node 15/15；外部对拍 5/5。
- 原始日志：`evidence/review-fix-gates.log`。

### 重复 chunked 最终复核补修

- Transfer-Encoding 要求 `chunked` 恰好出现一次且位于最后；覆盖单字段、多字段、大小写与参数化重复。
- 主线程复验：MoonBit 45/45、native/WASM 109,139 字节、Node 15/15、外部对拍 5/5。
- 终审 medium 补修：TE 参数按 quoted-string 状态拆分逗号，合法 `gzip; p="a,b", chunked` 不再被误拒；未闭合引号返回 InvalidHeader。MoonBit 47/47、WASM 109,612 字节、Node 15/15、外部对拍 5/5。

## 2026-12-05 optimization

- Enforced digit-only Content-Length and hexadecimal-only chunk sizes.
- Made H1 body bounds overflow-safe.
- Made HTTP/2 SETTINGS application atomic across validation failures.
- Rejected HEADERS on fully closed streams.
- Added regressions for all four cases.
- `moon check --deny-warn`: passed; `moon test -j 1`: 51/51 passed.
- Native/WASM/Node smoke: passed; staged `web/main.wasm` 112,697 bytes.
- External cross-check: 5/5 groups passed.

## 2026-12-05 critic remediation

- Allowed legal BWS before chunk-extension semicolons while keeping signed chunk sizes invalid.
- Added a regression; MoonBit tests are now 52/52.
