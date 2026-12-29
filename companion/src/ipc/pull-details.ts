import { sanitizeText } from "../model";

const MAX_URL_CHARS = 2048;
const MAX_BODY_CHARS = 6000;
const MAX_MARKDOWN_CHARS = 65_536;
const comment = /<!--[\s\S]*?(?:-->|$)/g;
const lineBreak = /<br\s*\/?>/gi;
// Only real tags, so generics such as Map<string, number> stay.
const tag = /<\/?(?:a|b|blockquote|center|code|dd|details|div|dl|dt|em|font|h[1-6]|hr|i|img|kbd|li|ol|p|picture|pre|s|source|span|strong|sub|summary|sup|table|tbody|td|th|thead|tr|u|ul|video)(?:\s[^<>]*)?\/?>/gi;

export function githubUrl(value: unknown): string | undefined {
  if (typeof value !== "string" || value.length > MAX_URL_CHARS) return;
  const url = URL.parse(value);
  return url?.protocol === "https:" && url.host === "github.com" && !url.username && !url.password ? url.href : undefined;
}

/** Markdown as plain text, with its paragraphs and list lines. */
export function plainBody(markdown: unknown): string {
  if (typeof markdown !== "string") return "";
  const source = markdown.slice(0, MAX_MARKDOWN_CHARS).replace(comment, "").replace(lineBreak, "\n").replace(tag, "");
  const block = (text: string) => `${text}\n\n`;
  const cell = (text: string) => `${text} `;
  const text = Bun.markdown.render(source, {
    heading: block, paragraph: block, code: block, table: block,
    hr: () => "", image: () => "", tr: row => `${row}\n`, th: cell, td: cell,
    list: (items, { depth }) => depth ? `\n${items}` : block(items),
    listItem: (item, { depth, index, ordered, start = 1, checked }) =>
      `${"  ".repeat(Math.min(depth, 3))}${checked !== undefined ? `[${checked ? "x" : " "}]` : ordered ? `${start + index}.` : "•"} ${item.trim()}\n`,
  });
  const lines = text.split("\n").map(line => `${/^ {0,6}/.exec(line)![0]}${sanitizeText(line, MAX_MARKDOWN_CHARS) ?? ""}`.trimEnd());
  const plain = lines.join("\n").replace(/\n{3,}/g, "\n\n").replace(/^\n+/, "").trimEnd();
  return shortenBody(plain, MAX_BODY_CHARS);
}

const graphemes = new Intl.Segmenter();
export function shortenBody(text: string, max: number): string {
  if (text.length <= max) return text;
  const boundary = graphemes.segment(text).containing(max - 1)?.index ?? 0;
  return `${text.slice(0, boundary).trimEnd()}…`;
}

export function checkDetails(checks: readonly { state: string; name: unknown }[]) {
  const counted = (state: string) => checks.filter(check => check.state === state);
  const failing = counted("fail");
  return { passed: counted("pass").length, failed: failing.length, running: counted("pending").length,
    names: failing.slice(0, 4).map(check => sanitizeText(check.name, 60) ?? "Unnamed") };
}

export function pageFields(body: unknown, additions: unknown, deletions: unknown, files: unknown, createdAt: unknown) {
  const count = (value: unknown) => Number.isSafeInteger(value) && Number(value) >= 0 ? Number(value) : undefined;
  const opened = typeof createdAt === "string" ? Date.parse(createdAt) : NaN;
  return { body: typeof body === "string" ? plainBody(body) : undefined, additions: count(additions), deletions: count(deletions),
    files: count(files), opened_at: opened > 0 ? opened : undefined };
}