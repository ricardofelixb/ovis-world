import { fileOpenFields, filePacket, MAX_CANDIDATES, MAX_FILE_BYTES, type FileError, type FileRequest } from "../ipc/files";
import type { Send } from "../ipc/server";
import { sanitizeText, type AgentRecord } from "../model";
import { isAbsolutePath, isFilePath } from "../terminal/paths";
import { exec, execDeadline, offlineExec, rpcKind } from "./exec";
import type { HcTerminals } from "./terminal";

// The only input is $1. Git passes tracked names as NUL-separated arguments, not shell code.
// Strip no bytes from the prefix: its first NUL might be the file's first byte.
const resolveFile = `
resolve() {
  clean=$(realpath -- "$1" && printf .) || return 4
  clean=\${clean%??}
  if command -v cygpath >/dev/null 2>&1; then
    clean=$(cygpath -am "$clean" && printf .) || return 4
    clean=\${clean%??}
  fi
}
case "$1" in
  '~/'*) p=$HOME/\${1#??} ;;
  /*|[A-Za-z]:[\\\\/]*) p=$1 ;;
  *) p=./$1 ;;
esac
if [ ! -e "$p" ]; then
  case "$1" in */*|*\\\\*) exit 3 ;; esac
  top=$(git rev-parse --show-toplevel 2>/dev/null) || exit 3
  cd "$top" || exit 4
  matches=$(git ls-files -z --deduplicate | xargs -0 sh -c '
    name=$1; shift
    for path do
      [ "\${path##*/}" = "$name" ] && [ -f "./$path" ] || continue
      case "$path" in *"
"*) continue ;; esac
      printf "%s\\n" "./$path"
    done
  ' sh "$1" | head -n ${MAX_CANDIDATES})
  [ -n "$matches" ] || exit 3
  case "$matches" in *"
"*)
    printf 'matches\\0'
    printf '%s\\n' "$matches" | while IFS= read -r item; do
      resolve "$item" || exit 4
      printf '%s\\0' "$clean"
    done
    exit $? ;;
  esac
  p=$matches
fi
[ -f "$p" ] && [ -r "$p" ] || exit 4
resolve "$p" || exit 4
size=$(wc -c < "$clean") || exit 4
printf 'file\\0%s\\0%s\\0' "$clean" "$size"
[ "$size" -gt ${MAX_FILE_BYTES} ] || head -c 512 -- "$clean"
`;

const mimes = new Map(Object.entries({
  png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", webp: "image/webp", gif: "image/gif", bmp: "image/bmp",
  svg: "image/svg+xml", pdf: "application/pdf", mp4: "video/mp4", webm: "video/webm", mov: "video/quicktime",
  mp3: "audio/mpeg", wav: "audio/wav", ogg: "audio/ogg", flac: "audio/flac", m4a: "audio/mp4",
}));

function fileType(path: string, prefix: Buffer) {
  const mime = mimes.get(path.split(".").at(-1)!.toLowerCase());
  if (mime) return { mime, kind: mime === "application/pdf" ? "pdf" : mime.split("/")[0] };
  return prefix.includes(0) ? { mime: "application/octet-stream", kind: "binary" } : { mime: "text/plain", kind: "text" };
}

export function hcFiles(connection: () => HcTerminals | undefined, focused: (key: string) => AgentRecord | undefined,
  send: Send, owner: AbortSignal, binary: (packet: Buffer) => void, blocked: () => boolean) {
  type Held = { id: number; key: string; terminalId: string; scope: HcTerminals; abort: AbortController;
    info?: { path: string; size: number; text: boolean; prefix: Buffer }; on?: string };
  let held: Held | undefined;
  const close = () => { held?.abort.abort(); held = undefined; };
  owner.addEventListener("abort", close, { once: true });
  const current = (file: Held) => held === file && connection() === file.scope && focused(file.key)?.terminalId === file.terminalId;
  const sync = () => { if (held && !current(held)) close(); };
  const end = (stream_id: number, error?: FileError | "ambiguous", candidates?: string[]) =>
    send({ type: "file.end", stream_id, ...(error && { error }), ...(candidates && { candidates }) });

  async function step(file: Held, run: (signal: AbortSignal) => Promise<void>) {
    const deadline = execDeadline();
    try {
      await run(AbortSignal.any([file.abort.signal, deadline]));
    } catch (error) {
      if (!current(file)) return;
      close();
      const kind = rpcKind(error);
      end(file.id, deadline.aborted || error instanceof DOMException && error.name === "TimeoutError" ? "timeout"
        : offlineExec(error) ? "offline" : kind === "not_found" ? "not_found" : kind === "io" ? "denied" : "failed");
    }
  }

  function open({ stream_id, agent_key, path }: Extract<FileRequest, { type: "file.open" }>) {
    close();
    if (!isFilePath(path) || path.split(/[\\/]/).includes("..")) return end(stream_id, "failed");
    const scope = connection(), agent = focused(agent_key);
    const terminal = agent && scope?.roster.terminalFor(agent);
    const cwd = terminal?.foreground?.cwd || terminal?.cwd;
    const machine = agent && scope?.roster.hireMachine(agent.machineId);
    if (!scope || !agent || !machine || !cwd || agent.freshness !== "live") return end(stream_id, "offline");
    const { on } = machine;
    const file: Held = held = { id: stream_id, key: agent_key, terminalId: agent.terminalId, scope, on, abort: new AbortController() };
    void step(file, async signal => {
      const { code, stdout } = await exec(scope.client, { cwd, on }, ["sh", "-c", resolveFile, "sh", path], signal);
      if (!current(file)) return;
      if (code !== 0) {
        close();
        return end(stream_id, code === 3 ? "not_found" : code === 4 ? "denied" : "failed");
      }
      const mark = stdout.indexOf(0), stop = stdout.indexOf(0, mark + 1), last = stdout.indexOf(0, stop + 1);
      const tag = stdout.toString("utf8", 0, mark);
      if (tag === "matches") {
        const candidates = stdout.toString("utf8", mark + 1).split("\0").filter(p => isAbsolutePath(p) && !p.startsWith("~"));
        if (candidates.length < 2 || candidates.length > MAX_CANDIDATES) throw new Error("Invalid file candidates");
        close();
        return end(stream_id, "ambiguous", candidates);
      }
      const resolved = stdout.toString("utf8", mark + 1, stop), size = Number(stdout.toString("ascii", stop + 1, last).trim());
      const prefix = stdout.subarray(last + 1);
      if (tag !== "file" || stop <= mark || last <= stop + 1 || !isAbsolutePath(resolved) || resolved.startsWith("~") ||
        !Number.isSafeInteger(size) || size < 0) throw new Error("Invalid file metadata");
      if (size > MAX_FILE_BYTES) { close(); return end(stream_id, "too_large"); }
      if (prefix.length !== Math.min(512, size)) throw new Error("Incomplete file prefix");
      const type = fileType(resolved, prefix);
      file.info = { path: resolved, size, text: type.kind === "text", prefix };
      send({ type: "file.info", stream_id, path: resolved, name: sanitizeText(resolved.split(/[\\/]/).at(-1), 255) ?? "File", size, ...type });
    });
  }

  function read(file: Held, { path, size, text, prefix }: NonNullable<Held["info"]>) {
    file.info = undefined;
    void step(file, async signal => {
      const client = file.scope.client, on = file.on;
      let bytes: Buffer;
      if (text) {
        const result = await client.call<{ text: string; first: number; last: number; lines: number }>("file.read", { on, path }, signal);
        if (typeof result?.text !== "string" || result.first !== 1 || result.last !== result.lines || !Number.isSafeInteger(result.lines)
          || result.lines < 0) throw new Error("Incomplete text file");
        bytes = Buffer.from(result.text, "utf8");
      } else {
        const result = await exec(client, { on }, ["cat", path], signal);
        if (result.code !== 0) throw new Error("File read failed");
        bytes = result.stdout;
      }
      if (!current(file)) return;
      if (bytes.length > MAX_FILE_BYTES) { close(); return end(file.id, "too_large"); }
      if (bytes.length !== size || !bytes.subarray(0, prefix.length).equals(prefix)) throw new Error("File changed");
      while (blocked() && current(file)) { signal.throwIfAborted(); await Bun.sleep(10); }
      signal.throwIfAborted();
      if (!current(file)) return;
      binary(filePacket(file.id, bytes));
      close();
      end(file.id);
    });
  }

  return { sync, request(msg: FileRequest) {
    if (owner.aborted) return;
    sync();
    if (msg.type === "file.open") {
      if (Object.keys(msg).every(key => fileOpenFields.has(key))) open(msg);
    } else if (held?.id === msg.stream_id) {
      if (msg.type === "file.close") close();
      else if (held.info) read(held, held.info);
    }
  } };
}
