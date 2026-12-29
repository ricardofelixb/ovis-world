import { readFileSync } from "node:fs";
import wasmFile from "../../vendor/ghostty-wasm/ghostty-vt.wasm" with { type: "file" };
import { GhosttyEngine } from "../../vendor/ghostty-wasm/engine";
import { GhosttyModule } from "../../vendor/ghostty-wasm/module";
import type { GhosttyRun } from "../../vendor/ghostty-wasm/types";
export type { EngineCell, EngineModes, EngineRowText, GhosttyImage, GhosttyPixels, GhosttyRun, WrittenColor } from "../../vendor/ghostty-wasm/types";

export type CursorStyle = "bar" | "block" | "underline" | "hollow";
export interface EngineCursor {
  visible: boolean;
  x: number;
  y: number;
  style: CursorStyle;
  blinking: boolean;
  wideTail: boolean;
}

// Maps libghostty's GhosttyRenderStateCursorVisualStyle (0=bar, 1=block, 2=underline, 3=hollow).
const CURSOR_STYLES: readonly CursorStyle[] = ["bar", "block", "underline", "hollow"];

function isWideTail(runs: readonly GhosttyRun[] | undefined, x: number): boolean {
  if (!runs || x <= 0) return false;
  const target = x - 1;
  for (let i = 0; i < runs.length; i++) {
    const run = runs[i]!;
    if (run.x > target) return false;
    let col = run.x;
    const cells = run.cells;
    for (let j = 0; j < cells.length; j++) {
      const wide = cells[j]!.wide;
      if (col === target) return wide;
      col += wide ? 2 : 1;
      if (col > target) return false;
    }
  }
  return false;
}

export function cursorState(
  engine: GhosttyEngine,
  runsForRow: (y: number) => readonly GhosttyRun[] | undefined,
): EngineCursor {
  const c = engine.cursor();
  const style = CURSOR_STYLES[c.style] ?? "block";
  if (!c.visible) return { visible: false, x: 0, y: 0, style, blinking: false, wideTail: false };
  return { visible: true, x: c.x, y: c.y, style, blinking: c.blinking, wideTail: isWideTail(runsForRow(c.y), c.x) };
}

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
