import { sanitizeText } from "../model";
import { hasCredential } from "../model/credentials";

const rule = /^[─━═╌╍┄┅\-–—_┌┐└┘╭╮╰╯┏┓┗┛╔╗╚╝]{3,}$/u;
const promptMark = /^[>›❯]/u;
const boundary = /^[>›❯○▸✓⎿│┃║]/u;
const answerMark = /^[•●⏺]\s*/u;
const stepMark = /^[•●⏺○▸✓⎿]\s*/u;
const bottom = /^[└╰┗╚]/u;
const boxLine = /^[│┃║]/u;

export function cleanLine(line: string): string {
  const clean = sanitizeText(line, line.length) ?? "";
  return hasCredential(clean) ? "" : clean;
}

export const statusText = (value?: string | null) => value?.split(/\r?\n/).map(cleanLine).filter(Boolean).join(" ") ?? "";

export const clipPreview = (text: string, max = 520) => text.slice(0, max).replace(/\p{Cs}/gu, "").trimEnd();

function screenBody(screen: string) {
  const lines = Bun.stripANSI(screen).split(/\r?\n/).map(line => line.trim());
  const edge = lines.findLastIndex(line => rule.test(line));
  if (edge !== -1) {
    const above = lines.slice(0, edge).findLastIndex(line => rule.test(line));
    const inside = lines.slice(above + 1, edge).filter(Boolean);
    const framed = above !== -1 && (bottom.test(lines[edge]!) ? inside.every(line => boxLine.test(line))
      : inside.length > 0 && promptMark.test(inside[0]!));
    return lines.slice(0, framed ? above : edge);
  }
  const tail = lines.findLastIndex(Boolean);
  return tail >= 0 && promptMark.test(lines[tail]!) ? lines.slice(0, tail) : lines;
}

export function lastPrompt(screen: string) {
  const line = screenBody(screen).findLast(line => promptMark.test(line) && line.slice(1).trim());
  return line ? clipPreview(cleanLine(line.slice(1)), 200) : "";
}

export function recentSteps(screen: string, max = 3) {
  const lines = screenBody(screen);
  const steps = new Set<string>();
  for (let i = lines.length - 1; i >= 0 && steps.size < max; i--) {
    const line = lines[i]!;
    if (!stepMark.test(line)) continue;
    const step = clipPreview(cleanLine(line.replace(stepMark, "")), 80);
    if (step) steps.add(step);
  }
  return [...steps].reverse();
}

export function lastAnswer(screen: string, prompt?: string) {
  let lines = screenBody(screen);
  const words = prompt?.trim().split(/\s+/).slice(0, 5).join(" ");
  if (words) {
    const at = lines.findLastIndex(line => line.includes(words));
    if (at === -1) return "";
    lines = lines.slice(at + 1);
  }
  const answer: string[] = [];
  let trailing = "";
  for (const line of lines.reverse()) {
    if (boundary.test(line) || rule.test(line)) {
      if (answer.length || promptMark.test(line)) break;
      if (!trailing && stepMark.test(line)) trailing = cleanLine(line.replace(stepMark, ""));
      continue;
    }
    const text = cleanLine(line.replace(answerMark, ""));
    if (!text && !answer.length) continue;
    answer.push(text);
    if (answerMark.test(line)) break;
  }
  return clipPreview(answer.reverse().join("\n").trim()
    .replace(/\n{2,}/g, "\n\n").replace(/(?<=[^\n])\n(?=[^\n])/g, " ") || trailing);
}
