const MAX_PATH_LENGTH = 2048;
const PATH_RE = /^(?:\/(?!\/)|~\/|[A-Za-z]:[\\/])[^\u0000-\u001f\u007f-\u009f]+$/;
const RELATIVE_RE = /^(?![~/])(?!.*(?:^|\/)\.\.(?:\/|$))[^:\\\u0000-\u001f\u007f-\u009f]+$/;

/** A path from the root, the home folder or a Windows drive, but not a network share. */
export const isAbsolutePath = (path: unknown): path is string =>
  typeof path === "string" && path.length <= MAX_PATH_LENGTH && PATH_RE.test(path);
export const isFilePath = (path: unknown): path is string =>
  isAbsolutePath(path) || typeof path === "string" && path.length <= MAX_PATH_LENGTH && RELATIVE_RE.test(path);

export function fileUriPath(uri: string): string | null {
  // URL drops trailing control characters and normalizes dot segments before decoding.
  if (!/^file:\/\/\//i.test(uri) || /[\u0000-\u001f\u007f]/.test(uri)) return null;
  try {
    const url = new URL(uri);
    if (url.host || url.search || url.hash) return null;
    const path = decodeURIComponent(url.pathname);
    if (/[\u0000-\u001f\u007f]/.test(path) || /^[\\/]{2}/.test(path)) return null;
    return /^\/[A-Za-z]:[\\/]/.test(path) ? path.slice(1) : path;
  } catch {
    return null;
  }
}
