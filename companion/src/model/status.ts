const priority = { blocked: 6, failed: 5, done: 4, working: 3, waiting: 2, idle: 1, unknown: 0 };
export type KnownStatus = keyof typeof priority;

export function knownStatus(status?: string): KnownStatus {
  return status !== undefined && Object.hasOwn(priority, status) ? status as KnownStatus : "unknown";
}

export function rollupStatus(statuses: readonly (string | undefined)[]): KnownStatus {
  return statuses.reduce<KnownStatus>((held, word) => {
    const status = knownStatus(word);
    return priority[status] > priority[held] ? status : held;
  }, "unknown");
}

export function seenTurnOf(labels?: Readonly<Record<string, string>>): number | null {
  const value = labels?.["herdr.seen"];
  return value !== undefined && /^\d{1,15}$/.test(value) ? Number(value) : null;
}

export function shownStatusOfWord(word: string, turn?: number, labels?: Readonly<Record<string, string>>, firstTurn?: number): string {
  if (word !== "idle" && word !== "done") return word;
  const seen = seenTurnOf(labels);
  if (seen !== null) return (turn ?? 0) > seen ? "done" : "idle";
  return firstTurn !== undefined && (turn ?? 0) > firstTurn ? "done" : word;
}

export interface SeenFinish { pc: string; epoch: string; pane: string; id: number; answer?: string }

const name = (value: unknown): value is string => typeof value === "string" && value.length > 0 && value.length <= 300;

export function seenFinishBody(raw: unknown): SeenFinish | null {
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) return null;
  const { pc, epoch, pane, id, answer } = raw as Record<string, unknown>;
  if (!name(pc) || !name(epoch) || !name(pane) || typeof id !== "number" || !Number.isSafeInteger(id) || id <= 0) return null;
  if (answer !== undefined && (typeof answer !== "string" || answer.length > 2048)) return null;
  return { pc, epoch, pane, id, ...(answer === undefined ? {} : { answer }) };
}

export const seenFinishKey = ({ pc, epoch, pane }: Pick<SeenFinish, "pc" | "epoch" | "pane">): string =>
  JSON.stringify([pc, epoch, pane]);
