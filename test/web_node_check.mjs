import { readFile } from "node:fs/promises";
import { createRuntime } from "../web/runtime.mjs";

const module = await WebAssembly.compile(await readFile(new URL("../web/main.wasm", import.meta.url)));
const runtime = createRuntime(module);
const h2 = JSON.parse(runtime.run(["moonhttp-web", "h2", "000006040000000000000300000001"]).stdout);
if (h2.length !== 1 || h2[0].type !== "SETTINGS" || h2[0].stream_id !== 0 || h2[0].length !== 6) {
  throw new Error("HTTP/2 WASM frame contract failed");
}
const h1 = JSON.parse(runtime.run(["moonhttp-web", "h1", "474554202f20485454502f312e310d0a486f73743a20610d0a0d0a"]).stdout);
if (h1.method !== "GET" || h1.target !== "/" || h1.consumed !== 27) {
  throw new Error("HTTP/1 WASM parser contract failed");
}
console.log("moonhttp wasm smoke: H1 GET /, H2 SETTINGS");
