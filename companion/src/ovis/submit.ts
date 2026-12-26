import { createNativeClient, OvisError, type OvisTransport, type SessionTarget, type TerminalSendResult } from "@ovis/sdk/core";
import { wsEventsPath, type OvisSocketCloseEvent, type OvisSocketMessageEvent, type OvisWebSocketLike } from "@ovis/sdk/transport";
import type { ServerFeature, ServerMessage } from "@ovis/protocol/socket-frames";
import { inputReady, missingSubmitFeature } from "@ovis/protocol/submit";

export interface PreparedSubmit {
  attach(signal?: AbortSignal): void;
  send(message: string, signal?: AbortSignal): Promise<TerminalSendResult>;
  dispose(): void;
}

type EventSocket = OvisWebSocketLike & {
  addEventListener?(type: string, handle: (event: unknown) => void): void;
  removeEventListener?(type: string, handle: (event: unknown) => void): void;
};

/**
 * Pre-opens an Ovis submit WebSocket when recording starts and optionally
 * pre-sends keep_size attach while desk checks run, then hands the live socket
 * to @ovis/sdk's sessions.send() so all validation, feature checks, receipt
 * correlation and pending-outcome handling stay in one place.
 */
export function prepareSubmit(
  transport: OvisTransport,
  machineId: string | undefined,
  paneId: string,
  target?: SessionTarget,
): PreparedSubmit {
  const expectedPath = wsEventsPath(machineId ?? "local");
  const mode = { delivery: "immediate" as const, agentOnly: true as const, expectedTarget: target?.binding };
  const expectedAttach = JSON.stringify({ type: "attach", pane_id: paneId, cols: 80, rows: 24, keep_size: true });

  let raw: EventSocket | undefined;
  let unlisten: (() => void) | undefined;
  let featuresFrame: OvisSocketMessageEvent | undefined;
  let offered: ServerFeature[] | undefined;
  let readyFrame: OvisSocketMessageEvent | undefined;
  const earlyFrames: OvisSocketMessageEvent[] = [];
  let attachRequested = false;
  let attachSent = false;
  let rawClosed = false;
  let rawFailed = false;
  let closeEvent: OvisSocketCloseEvent = { code: 1006, reason: "" };
  let handedOff = false;
  let disposed = false;
  let liveProxy: OvisWebSocketLike | undefined;

  function tryAttach() {
    if (!raw || !offered || attachSent || rawClosed || rawFailed || disposed || handedOff) return;
    if (missingSubmitFeature(new Set(offered), mode, true)) return;
    attachSent = true;
    try { raw.send(expectedAttach); } catch { rawFailed = true; }
  }

  function bufferFrame(event: OvisSocketMessageEvent) {
    let frame: ServerMessage | null = null;
    try { frame = JSON.parse(String(event.data)) as ServerMessage; } catch { return; }
    if (!frame || typeof frame !== "object" || typeof frame.type !== "string") return;
    if (!featuresFrame && (frame.type === "features" || frame.type === "snapshot")) {
      featuresFrame = event;
      offered = Array.isArray(frame.features) ? frame.features : [];
      if (attachRequested) tryAttach();
      return;
    }
    if (frame.type === "role-ack" && frame.mode === "observe") {
      earlyFrames.push(event);
      return;
    }
    if (frame.type === "error" && frame.operation !== "session.snapshot" &&
        (frame.pane_id === undefined || frame.pane_id === paneId)) {
      earlyFrames.push(event);
      return;
    }
    if (!attachSent) return;
    if (frame.type === "input-ready" && frame.pane_id === paneId) {
      readyFrame = inputReady(frame) ? event : undefined;
    } else if (frame.type === "output-recovering" && frame.pane_id === paneId) {
      readyFrame = undefined;
    } else if ((frame.type === "pane-exited" || frame.type === "pty-exit") && frame.pane_id === paneId) {
      readyFrame = undefined;
      earlyFrames.push({ data: JSON.stringify({ type: "error", code: "pane_not_found", pane_id: paneId, message: "Pane exited before submission." }) });
    }
  }

  function closeRaw() {
    const own = raw;
    raw = undefined;
    unlisten?.();
    unlisten = undefined;
    if (own) {
      try { own.close(1000, "Done"); } catch { /* already closed */ }
    }
  }

  try {
    const socket = raw = transport.openSocket(expectedPath) as EventSocket;
    const onOpen = (event: unknown) => { liveProxy?.onopen?.(event); };
    const onMessage = (event: unknown) => {
      const msg = event as OvisSocketMessageEvent;
      if (liveProxy) liveProxy.onmessage?.(msg);
      else bufferFrame(msg);
    };
    const onError = (event: unknown) => {
      rawFailed = true;
      liveProxy?.onerror?.(event);
    };
    const onClose = (event: unknown) => {
      rawClosed = true;
      closeEvent = (event as OvisSocketCloseEvent) ?? { code: 1006, reason: "" };
      liveProxy?.onclose?.(closeEvent);
    };
    if (socket.addEventListener && socket.removeEventListener) {
      socket.addEventListener("open", onOpen);
      socket.addEventListener("message", onMessage);
      socket.addEventListener("error", onError);
      socket.addEventListener("close", onClose);
      unlisten = () => {
        socket.removeEventListener?.("open", onOpen);
        socket.removeEventListener?.("message", onMessage);
        socket.removeEventListener?.("error", onError);
        socket.removeEventListener?.("close", onClose);
      };
    } else {
      socket.onopen = onOpen;
      socket.onmessage = onMessage;
      socket.onerror = onError;
      socket.onclose = onClose;
      unlisten = () => { socket.onopen = socket.onmessage = socket.onerror = socket.onclose = null; };
    }
  } catch {
    rawFailed = true;
  }

  function attach(signal?: AbortSignal) {
    if (disposed || handedOff || rawClosed || rawFailed || signal?.aborted) return;
    attachRequested = true;
    tryAttach();
  }

  function send(message: string, signal?: AbortSignal): Promise<TerminalSendResult> {
    if (disposed) {
      return Promise.reject(new OvisError({ kind: "timeout", code: "aborted", message: "The send was aborted." }));
    }
    handedOff = true;
    let claimed = false;
    let flushHandoff: (() => void) | undefined;
    const warmTransport: OvisTransport = {
      ...transport,
      openSocket(path: string): OvisWebSocketLike {
        const hasRefusal = earlyFrames.length > 0 || (offered !== undefined && !!missingSubmitFeature(new Set(offered), mode, true));
        if (claimed || path !== expectedPath || !raw || (!hasRefusal && (rawClosed || rawFailed || raw.readyState >= 2))) {
          closeRaw();
          return transport.openSocket(path);
        }
        claimed = true;
        const own = raw;
        let attachElided = false;
        let proxyClosed = false;
        const proxy: OvisWebSocketLike = {
          CONNECTING: 0, OPEN: 1, CLOSING: 2, CLOSED: 3,
          get readyState() { return proxyClosed ? 3 : own.readyState; },
          get bufferedAmount() { return own.bufferedAmount ?? 0; },
          onopen: null, onmessage: null, onclose: null, onerror: null,
          send(data) {
            if (attachSent && !attachElided && String(data) === expectedAttach) {
              attachElided = true;
              const ready = readyFrame;
              readyFrame = undefined;
              if (ready && !proxyClosed) proxy.onmessage?.(ready);
              return;
            }
            own.send(data);
          },
          close(code, reason) {
            if (proxyClosed) return;
            proxyClosed = true;
            liveProxy = undefined;
            unlisten?.();
            unlisten = undefined;
            if (raw === own) raw = undefined;
            try { own.close(code, reason); } catch { /* already closed */ }
          },
        };
        flushHandoff = () => {
          if (proxyClosed) return;
          if (featuresFrame) proxy.onmessage?.(featuresFrame);
          for (const frame of earlyFrames) {
            if (proxyClosed) return;
            proxy.onmessage?.(frame);
          }
          if (proxyClosed) return;
          liveProxy = proxy;
          if (rawClosed) proxy.onclose?.(closeEvent);
        };
        return proxy;
      },
    };
    const result = createNativeClient({ transport: warmTransport }, machineId ?? "local")
      .sessions.get(paneId)
      .send(message, { signal, ...(target && { target }) });
    if (claimed) flushHandoff?.();
    else closeRaw();
    return result;
  }

  function dispose() {
    if (disposed) return;
    disposed = true;
    liveProxy = undefined;
    closeRaw();
  }

  return { attach, send, dispose };
}
