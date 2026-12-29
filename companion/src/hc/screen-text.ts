import { sanitizeText } from "../model";
import { hasCredential } from "../model/credentials";

const rule = /^[─━═╌╍┄┅\-–—_┌┐└┘╭╮╰╯┏┓┗┛╔╗╚╝]{3,}$/u;
const promptMark = /^[>›❯]/u;
const boundary = /^[>›❯○▸✓⎿│┃║]/u;
const answerMark = /^[•●⏺]\s*/u;
const bottom = /^[└╰┗╚]/u;
const boxLine = /^[│┃║]/u;

export function cleanLine(line: string): string {
  const clean = sanitizeText(line, line.length) ?? "";
  return hasCredential(clean) ? "" : clean;
}

export const statusText = (value?: string | null) => value?.split(/\r?\n/).map(cleanLine).filter(Boolean).join(" ") ?? "";

export const clipPreview = (text: string) => text.slice(0, 520).replace(/\p{Cs}/gu, "").trimEnd();

export function lastAnswer(screen: string, prompt?: string) {
  let lines = Bun.stripANSI(screen).split(/\r?\n/).map(line => line.trim());
  const edge = lines.findLastIndex(line => rule.test(line));
  if (edge !== -1) {
    const above = lines.slice(0, edge).findLastIndex(line => rule.test(line));
    const inside = lines.slice(above + 1, edge).filter(Boolean);
    const framed = above !== -1 && (bottom.test(lines[edge]!) ? inside.every(line => boxLine.test(line))
      : inside.length > 0 && promptMark.test(inside[0]!));
    lines = lines.slice(0, framed ? above : edge);
  } else {
    const tail = lines.findLastIndex(Boolean);
    if (tail >= 0 && promptMark.test(lines[tail]!)) lines = lines.slice(0, tail);
  }
  const words = prompt?.trim().split(/\s+/).slice(0, 5).join(" ");
  if (words) {
    const at = lines.findLastIndex(line => line.includes(words));
    if (at === -1) return "";
    lines = lines.slice(at + 1);
  }
  const answer: string[] = [];
  for (const line of lines.reverse()) {
    if (boundary.test(line) || rule.test(line)) break;
    answer.push(line.replace(answerMark, ""));
    if (answerMark.test(line)) break;
  }
  return clipPreview(answer.reverse().map(cleanLine).join("\n").trim()
    .replace(/\n{2,}/g, "\n\n").replace(/(?<=[^\n])\n(?=[^\n])/g, " "));
}
