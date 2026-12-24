import type { PullRequestView } from "@ovis/protocol/pull-request";
import { sanitizeText } from "../model";
import type { PullPage } from "./extensions/github";
import { cutText } from "./protocol";

const MAX_URL_CHARS = 2048;
const MAX_BODY_CHARS = 6000;
const MAX_MARKDOWN_CHARS = 65_536;
const FAILING_NAMES = 4;
const MAX_REVIEW_THREADS = 6;
const MAX_THREAD_BODY_CHARS = 300;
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
  return plain.length > MAX_BODY_CHARS ? `${cutText(plain, MAX_BODY_CHARS - 1).trimEnd()}…` : plain;
}

export function viewDetails(view: PullRequestView) {
  const counted = (state: string) => view.checks.filter(check => check.state === state);
  const failing = counted("fail");
  const review_threads = (view.threads ?? []).flatMap(thread => {
    const path = sanitizeText(thread.path, 120);
    if (!path) return [];
    const raw = plainBody(thread.body);
    const body = raw.length > MAX_THREAD_BODY_CHARS ? `${cutText(raw, MAX_THREAD_BODY_CHARS - 1).trimEnd()}…` : raw;
    const author = sanitizeText(thread.author, 60);
    return [{
      path,
      ...(Number.isSafeInteger(thread.line) && thread.line! > 0 && { line: thread.line! }),
      ...(author && { author }),
      body,
      ...(Number.isSafeInteger(thread.comments) && thread.comments > 1 && { comments: thread.comments }),
    }];
  }).slice(0, MAX_REVIEW_THREADS);
  return {
    url: githubUrl(view.url),
    head: sanitizeText(view.head_ref, 120),
    base: sanitizeText(view.base_ref, 120),
    checks: {
      passed: counted("pass").length, failed: failing.length, running: counted("pending").length,
      names: failing.slice(0, FAILING_NAMES).map(check => sanitizeText(check.name, 60) ?? "Unnamed"),
    },
    threads: view.threads?.length ?? 0,
    ...(review_threads.length > 0 && { review_threads }),
  };
}

export function pageDetails(page: PullPage) {
  const count = (value: unknown) => Number.isSafeInteger(value) && Number(value) >= 0 ? Number(value) : undefined;
  const opened = typeof page.created_at === "string" ? Date.parse(page.created_at) : NaN;
  return {
    body: plainBody(page.body), additions: count(page.additions), deletions: count(page.deletions),
    files: count(page.changed_files), opened_at: opened > 0 ? opened : undefined,
  };
}
