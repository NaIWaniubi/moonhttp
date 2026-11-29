# MoonHTTP benchmark

Command:

```bash
moon build --target native --release cmd/main
_build/native/release/build/cmd/main/main.exe bench --streams 64 --bytes 1048576
```

The benchmark opens 64 multiplexed streams, sends 1 MiB per stream in 16 KiB DATA frames, and replenishes both stream and connection windows after each frame. Seven consecutive runs were retained in `submission/evidence/bench.json`.

| Metric | Result |
|---|---:|
| Streams | 64 |
| Bytes per stream | 1,048,576 |
| DATA frames per run | 4,096 |
| Median elapsed | 21,569.3 µs |
| Median throughput | 189,899.5 frames/s |

This measures the in-memory H2 state machine and frame construction, not TCP/TLS throughput.
