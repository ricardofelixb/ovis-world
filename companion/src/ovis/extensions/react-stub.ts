// Companion uses only pure functions from Ovis fork's speech.ts, never its React hook.
export function useSyncExternalStore<T>(
  _subscribe: (onStoreChange: () => void) => () => void,
  _getSnapshot: () => T,
  _getServerSnapshot?: () => T,
): T {
  throw new Error("React hooks are not available in ovis-world companion");
}
