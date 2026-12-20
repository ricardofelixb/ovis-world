import { readFileSync } from "node:fs";
import wasmFile from "@ovis/ghostty-wasm/ghostty-vt.wasm" with { type: "file" };
import { GhosttyEngine } from "@ovis/ghostty-wasm/engine";
import { GhosttyModule } from "@ovis/ghostty-wasm/module";
export type { EngineCell, EngineCursor, EngineRowText, GhosttyImage, GhosttyPixels, GhosttyRun, WrittenColor } from "@ovis/ghostty-wasm/types";

// A single 1:2 pitch for Kitty placements, independent of the viewing surface.
export const CELL_W = 10, CELL_H = 20;

// Only compiled code is shared. Each focus gets fresh, disposable linear memory.
let wasm: WebAssembly.Module | undefined;
export function newEngine(cols: number, rows: number, onHold: (held: boolean) => void) {
  wasm ??= new WebAssembly.Module(readFileSync(wasmFile));
  const engine = new GhosttyEngine(new GhosttyModule(new WebAssembly.Instance(wasm)), cols, rows,
    { widths: "core", images: 32n * 1024n * 1024n, scrollbackBytes: 8 * 1024 * 1024, events: { onHold } });
  engine.resize(cols, rows, CELL_W, CELL_H);
  return engine;
}
