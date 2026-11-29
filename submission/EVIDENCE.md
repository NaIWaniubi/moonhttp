# MoonHTTP evidence

Date: 2026-11-29. Toolchain: MoonBit 0.1.20261023 (3778465), Windows 10.0.22631 x64, Node 24.22.1.

| Gate | Command | Result |
|---|---|---|
| Check | `moon check --deny-warn` | passed |
| Tests | `moon test -j 1` | 22/22 passed |
| Native | `moon build --target native --release cmd/main` | passed |
| WASM | `bash web/build.sh` | passed, 58,204 bytes |
| WASM smoke | `node test/web_node_check.mjs` | H1 GET / and H2 SETTINGS passed |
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
