// Minimal Web Audio types for typechecking Ovis fork's browser speech.ts (unused at runtime in companion).
interface AudioBuffer {
  readonly duration: number;
  getChannelData(channel: number): Float32Array;
}
interface AudioBufferSourceNode {
  buffer: AudioBuffer | null;
  onended: (() => void) | null;
  connect(destination: unknown): void;
  start(when?: number): void;
  stop(): void;
}
interface AudioContext {
  readonly currentTime: number;
  readonly sampleRate: number;
  readonly state: "suspended" | "running" | "closed";
  readonly destination: unknown;
  createBuffer(channels: number, length: number, sampleRate: number): AudioBuffer;
  createBufferSource(): AudioBufferSourceNode;
  resume(): Promise<void>;
  suspend(): Promise<void>;
}
declare var AudioContext: {
  new (options?: { sampleRate?: number }): AudioContext;
};
