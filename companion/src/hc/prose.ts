import { hasCredential } from "../model/credentials";

export const clipPreview = (text: string, max = 520) => text.slice(0, max).replace(/\p{Cs}/gu, "").trimEnd();

const indented = /^(?: {4}| {0,3}\t)/u;
const mark = /^(?:\s*(?:#{1,6}|[-*+]|\d+[.)])\s+|(?: {0,3}> ?)+)/u;
const link = /!?\[([^\]\n]{0,200})\]\(([^()\s]{1,2000})(?:\s+"[^"\n]{0,200}")?\)/gu;
const standalone = /^(?:(?:https?|file):\/\/\S+|`?(?:(?:[\w.-]+\/)+|[~.]?\/|\.\.\/|[A-Za-z]:\\)[^\s`]+`?)$/u;

// Keep row boundaries until the screen reader has selected the answer block.
export function proseRows(lines: string[]) {
  let fence = "", diff = false, pem = false;
  return lines.map(line => {
    const marker = /^\s*(?:>\s*)?(`{3,}|~{3,})/.exec(line)?.[1];
    if (marker) {
      if (!fence) fence = marker;
      else if (marker[0] === fence[0] && marker.length >= fence.length) fence = "";
      return "";
    }
    if (fence) return "";
    if (/-----BEGIN [A-Z0-9 ]+-----/.test(line)) pem = true;
    if (pem) {
      if (/-----END [A-Z0-9 ]+-----/.test(line)) pem = false;
      return "";
    }
    if (indented.test(line)) return "";
    if (/^\s*(?:diff --git |index [a-f0-9]+\.\.|--- \S|\+\+\+ \S|@@ )/.test(line)) diff = true;
    if (diff && line.trim()) return "";
    diff = false;
    return line;
  });
}

export function prose(value: string, max = 520) {
  const lines = proseRows(Bun.stripANSI(value).split(/\r?\n/)).map(line => {
    const body = line.replace(mark, "").trim();
    if (standalone.test(body) || body.length > 65536 || hasCredential(body)) return "";
    const plain = body.replace(link, "$1").replace(/[\p{Cc}\p{Cf}]/gu, " ").replace(/\s+/gu, " ");
    return hasCredential(plain) ? "" : plain;
  });
  return clipPreview(lines.join("\n").trim().replace(/\n{2,}/g, "\n\n").replace(/(?<=[^\n])\n(?=[^\n])/g, " "), max);
}
