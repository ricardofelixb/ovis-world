import { readFileSync } from "node:fs";
import wasmFile from "@ovis/ghostty-wasm/ghostty-vt.wasm" with { type: "file" };
import { GhosttyEngine } from "@ovis/ghostty-wasm/engine";
import { GhosttyModule } from "@ovis/ghostty-wasm/module";
export type { EngineCell, EngineCursor, EngineRowText, GhosttyRun, WrittenColor } from "@ovis/ghostty-wasm/types";

// Only compiled code is shared. Each focus gets fresh, disposable linear memory.
let wasm: WebAssembly.Module | undefined;
export function newEngine(cols: number, rows: number, onHold: (held: boolean) => void) {
  wasm ??= new WebAssembly.Module(readFileSync(wasmFile));
  return new GhosttyEngine(new GhosttyModule(new WebAssembly.Instance(wasm)), cols, rows,
    { widths: "core", images: false, scrollbackBytes: 8 * 1024 * 1024, events: { onHold } });
}
