import { sanitizeText } from "../model";
import { hasCredential } from "../model/credentials";
import { clipPreview, prose, proseRows } from "./prose";
import { describeCommand } from "./steps";

export { clipPreview };

const rule = /^[─━═╌╍┄┅\-–—_┌┐└┘╭╮╰╯┏┓┗┛╔╗╚╝]{3,}$/u;
const promptMark = /^[>›❯]/u;
const boundary = /^[>›❯○▸✓⎿│┃║]/u;
const answerMark = /^[•●⏺]\s*/u;
const stepMark = /^[•●⏺○▸✓⎿]\s*/u;
const bottom = /^[└╰┗╚]/u;
const boxLine = /^[│┃║]/u;
const codexFooter = /^(?:←|\? for shortcuts\b|\d+% context left\b|⚠\s*\d+\s*warnings?\b)|\s·\s/u;
const spinner = /^(?:Working|Thinking|Loading|Reasoning|Reconnecting|Waiting for background terminals?)(?:[.!…\s]*$|\s*\(|[.…]{1,3})|\besc to interrupt\b/i;
const invocation = /^(?:\$ |(?:You ran|Ran) (?=\S)|Running\s*\(\s*|(?:Running )?(?=(?:[\w./~-]+\/)?(?:bash|sh|zsh|bun|npm|pnpm|yarn|git|gh|rg|grep|cat|ls|cd|curl|echo|python3?|node)\s+\S))/;
const shellSyntax = /["'`|;&]|\b(?:bun\s+-e|sh\s+-c)\b/;
const toolChrome = /^(?:Explored|Called|Edited|Updated Plan)(?:\s|$)/;

export function cleanLine(line: string): string {
  const clean = sanitizeText(line, line.length) ?? "";
  return hasCredential(clean) ? "" : clean;
}

export const statusText = (value?: string | null) => value?.split(/\r?\n/).map(cleanLine).filter(Boolean).join(" ") ?? "";

export function screenProse(value?: string | null) {
  const rows = proseRows(Bun.stripANSI(value ?? "").split(/\r?\n/));
  return prose(rows.filter(line => !chrome(line.trim())).join("\n"));
}

function chrome(line: string) {
  return spinner.test(line) || invocation.test(line) || toolChrome.test(line) || /^Worked for\s+<?\d/.test(line);
}

function screenBody(screen: string) {
  const raw = Bun.stripANSI(screen).split(/\r?\n/);
  const lines = raw.map(line => line.trim());
  const composer = lines.findLastIndex(line => /^›(?:\s|$)/u.test(line));
  const footer = lines.slice(composer + 1).filter(Boolean);
  if (composer >= 0 && footer.length > 0 && footer.length <= 4 && footer.every(line => codexFooter.test(line))) {
    return raw.slice(0, composer);
  }
  const edge = lines.findLastIndex(line => rule.test(line));
  if (edge !== -1) {
    const above = lines.slice(0, edge).findLastIndex(line => rule.test(line));
    const inside = lines.slice(above + 1, edge).filter(Boolean);
    const framed = above !== -1 && (bottom.test(lines[edge]!) ? inside.every(line => boxLine.test(line))
      : inside.length > 0 && promptMark.test(inside[0]!));
    return raw.slice(0, framed ? above : edge);
  }
  const tail = lines.findLastIndex(Boolean);
  return tail >= 0 && promptMark.test(lines[tail]!) ? raw.slice(0, tail) : raw;
}

export function lastPrompt(screen: string) {
  const line = screenBody(screen).map(line => line.trim()).findLast(line => promptMark.test(line) && line.slice(1).trim());
  return line ? prose(line.slice(1).trimStart(), 200) : "";
}

function unpad(line: string) {
  return line.replace(/^ {1,3}(?=\S)/, "").trimEnd();
}

export function recentSteps(screen: string, max = 3) {
  const lines = proseRows(screenBody(screen).map(unpad));
  const steps = new Set<string>();
  for (let i = lines.length - 1; i >= 0 && steps.size < max; i--) {
    const line = lines[i]!.trim();
    if (promptMark.test(line)) break;
    if (!stepMark.test(line)) continue;
    const body = line.replace(stepMark, "");
    if (spinner.test(body)) continue;
    const prefix = body.match(invocation)?.[0];
    if (prefix !== undefined) {
      const command = body.slice(prefix.length);
      steps.add(describeCommand(prefix.trimEnd().endsWith("(") ? command.replace(/\)$/, "") : command)[1]);
    } else if (!answerMark.test(line) && !toolChrome.test(body) && !shellSyntax.test(body)) {
      const step = prose(body, 80);
      if (step) steps.add(step);
    }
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
  // Remove code before looking for prompt and tool markers inside the answer.
  const rows = lines.map(unpad);
  const safe = proseRows(rows.map(line => line.replace(answerMark, "")));
  const answer: string[] = [];
  for (let i = rows.length - 1; i >= 0; i--) {
    const line = rows[i]!, body = safe[i]!;
    if (boundary.test(body) || rule.test(body) || chrome(body)) {
      if (answer.length || promptMark.test(body)) break;
      continue;
    }
    if (!body && !answer.length) continue;
    answer.push(body);
    if (answerMark.test(line)) break;
  }
  return prose(answer.reverse().join("\n"));
}
