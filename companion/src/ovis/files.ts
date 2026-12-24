const MAX_PATH_LENGTH = 2048;
const PATH_RE = /^(?:\/(?!\/)|~\/|[A-Za-z]:[\\/])[^\u0000-\u001f\u007f-\u009f]+$/;

/** A path from the root, the home folder or a Windows drive. A network share is none of these. */
export const isFilePath = (path: unknown): path is string =>
  typeof path === "string" && path.length <= MAX_PATH_LENGTH && PATH_RE.test(path);
