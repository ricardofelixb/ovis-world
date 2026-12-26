import { OvisChannel, OvisError, type OvisTransport, type SessionTarget, type TerminalSendResult } from "@ovis/sdk/core";
import { toOvisError } from "@ovis/sdk/errors";
import { withoutTrailingBreaks } from "@ovis/protocol/launch-rules";
import { wsEventsPath } from "@ovis/protocol/machines";
import type { ClientMessage, ServerFeature, ServerMessage } from "@ovis/protocol/socket-frames";
import { inputReady, missingSubmitFeature, submitFrame, submitReceipts, SUBMIT_TIMEOUT_MS } from "@ovis/protocol/submit";
import { submitNotTyped } from "@ovis/protocol/submit-outcome";

export interface PreparedSubmit {
  attach(signal?: AbortSignal): void;
  send(message: string, signal?: AbortSignal): Promise<TerminalSendResult>;
  dispose(): void;
}

type Phase = "features" | "opened" | "attaching" | "attached" | "receipt" | "done";

/**
 * Pre-opens an Ovis submit WebSocket when recording starts, overlaps keep_size
 * attach with desk verification, and dispatches submit immediately once ready.
 * If the pre-warmed socket drops before send() is invoked, send() opens one
 * fresh socket; once a submit frame has been written, it never retries.
 */
export function prepareSubmit(
  transport: OvisTransport,
  machineId: string | undefined,
  paneId: string,
  target?: SessionTarget,
): PreparedSubmit {
  const path = wsEventsPath(machineId ?? "local");
  const mode = { delivery: "immediate" as const, agentOnly: true as const, expectedTarget: target?.binding };
  const request = { type: "submit" as const, paneId };
  const requestId = 1;

  let channel: OvisChannel | undefined;
  let phase: Phase = "features";
  let attachRequested = false;
  let pendingId: string | undefined;
  let pendingText: string | undefined;
  let sendSignal: AbortSignal | undefined;
  let sendResolve: ((result: TerminalSendResult) => void) | undefined;
  let sendReject: ((error: OvisError) => void) | undefined;
  let deadline: ReturnType<typeof setTimeout> | undefined;
  let droppedBeforeSend = false;
  let permanentFailure: OvisError | undefined;
  let disposed = false;

  const clearTimer = () => {
    clearTimeout(deadline);
    deadline = undefined;
  };

  const cleanupChannel = () => {
    clearTimer();
    if (sendSignal) sendSignal.removeEventListener("abort", onAbort);
    const own = channel;
    channel = undefined;
    own?.dispose(1000, "Done");
  };

  const fail = (error: OvisError, transientBeforeSend = false) => {
    if (phase === "done") return;
    phase = "done";
    cleanupChannel();
    const reject = sendReject;
    sendResolve = sendReject = pendingText = sendSignal = undefined;
    if (reject) {
      reject(error);
    } else if (transientBeforeSend) {
      droppedBeforeSend = true;
    } else {
      permanentFailure = error;
    }
  };

  function lost(code: "aborted" | "timeout" | "socket_closed" | "socket_error", mayHaveSubmitted = phase === "receipt") {
    const transient = !sendReject && !mayHaveSubmitted && (code === "socket_closed" || code === "socket_error");
    fail(new OvisError({
      kind: mayHaveSubmitted ? "outcome_unknown" : code === "aborted" || code === "timeout" ? "timeout" : "unreachable",
      code,
      message: mayHaveSubmitted
        ? "Submit was not confirmed. Read the pane before retrying."
        : `The send ended before submission (${code}).`,
    }), transient);
  }

  const pendingUnconfirmed = () => fail(new OvisError({
    kind: "outcome_unknown", code: "pending_unconfirmed",
    message: "The host held the message or could not confirm delivery. Check the pane before sending again.",
  }));

  const onAbort = () => lost("aborted");

  const write = (frame: ClientMessage) => {
    try {
      if (!channel?.send(frame)) lost("socket_closed", false);
    } catch {
      lost("socket_error");
    }
  };

  const dispatchSubmit = () => {
    if (phase !== "attached" || pendingText === undefined) return;
    const text = pendingText;
    pendingText = undefined;
    clearTimer();
    deadline = setTimeout(() => lost("timeout"), SUBMIT_TIMEOUT_MS);
    phase = "receipt";
    write(submitFrame(requestId, paneId, text, mode));
  };

  const doAttach = () => {
    if (phase !== "opened") return;
    phase = "attaching";
    write({ type: "attach", pane_id: paneId, cols: 80, rows: 24, keep_size: true });
  };

  const checkFeatures = (offered: readonly ServerFeature[]) => {
    const missing = missingSubmitFeature(new Set(offered), mode, true);
    if (missing) {
      fail(new OvisError({
        kind: "unsupported",
        code: missing === "session-target" ? "session_target_unsupported"
          : missing === "agent-only" ? "agent_only_unsupported" : "delivery_unsupported",
        message: `This Ovis host does not support "immediate" delivery (requires ${missing}).`,
      }));
      return;
    }
    phase = "opened";
    if (attachRequested) doAttach();
  };

  const handleMessage = (frame: ServerMessage) => {
    if (phase === "features" && (frame.type === "features" || frame.type === "snapshot")) {
      checkFeatures(Array.isArray(frame.features) ? frame.features : []);
    } else if (frame.type === "role-ack" && frame.mode === "observe") {
      fail(new OvisError({
        kind: phase === "receipt" ? "outcome_unknown" : "forbidden",
        code: "read_only",
        message: "This connection can only observe.",
      }));
    } else if ((phase === "attaching" || phase === "attached") && frame.type === "input-ready" && frame.pane_id === paneId) {
      if (inputReady(frame)) {
        phase = "attached";
        dispatchSubmit();
      } else {
        phase = "attaching";
      }
    } else if (phase === "attached" && frame.type === "output-recovering" && frame.pane_id === paneId) {
      phase = "attaching";
    } else if ((phase === "attaching" || phase === "attached") &&
        (frame.type === "pane-exited" || frame.type === "pty-exit") && frame.pane_id === paneId) {
      fail(new OvisError({ kind: "conflict", code: "pane_not_found", message: "Pane exited before submission." }));
    } else if (pendingId !== undefined && frame.type === "pending-messages" && frame.pane_id === paneId) {
      const removed = frame.removed?.find(row => row.id === pendingId);
      const state = frame.messages.find(row => row.id === pendingId)?.state;
      if (removed?.outcome === "sent" || removed?.outcome === "consumed") {
        phase = "done";
        cleanupChannel();
        const resolve = sendResolve;
        sendResolve = sendReject = pendingText = sendSignal = undefined;
        resolve?.({ ok: true });
      } else if (removed || state === "held" || state === "uncertain") {
        pendingUnconfirmed();
      }
    } else if (phase === "receipt" && pendingId === undefined && frame.type === "submit-result") {
      const [receipt] = submitReceipts(frame, id => id === requestId ? request : undefined);
      if (!receipt) return;
      if (receipt.ok) {
        if (receipt.pending) {
          if (receipt.pending.state === "held" || receipt.pending.state === "uncertain" || !receipt.pending.id) pendingUnconfirmed();
          else pendingId = receipt.pending.id;
          return;
        }
        phase = "done";
        cleanupChannel();
        const resolve = sendResolve;
        sendResolve = sendReject = pendingText = sendSignal = undefined;
        resolve?.({
          ok: true,
          ...(receipt.pending !== undefined ? { pending: receipt.pending } : {}),
          ...(receipt.typed_now !== undefined ? { typed_now: receipt.typed_now } : {}),
        });
      } else {
        fail(new OvisError({
          kind: receipt.code === "read_only" ? "forbidden"
            : receipt.code === "session_target_unsupported" ? "unsupported"
            : !submitNotTyped(receipt.code ?? "") ? "outcome_unknown" : "conflict",
          code: receipt.code ?? "submit_refused",
          message: receipt.message ?? "Terminal submit was refused.",
          upstream: true,
        }));
      }
    } else if (frame.type === "error" && frame.operation !== "session.snapshot" &&
        (frame.pane_id === undefined || frame.pane_id === paneId)) {
      fail(new OvisError({
        kind: frame.code === "session_target_unsupported" ? "unsupported"
          : phase === "receipt" ? "outcome_unknown"
          : frame.code === "read_only" ? "forbidden"
          : frame.code === "not_found" || frame.code === "pane_not_found" ? "not_found" : "conflict",
        code: frame.code,
        message: frame.message,
        upstream: true,
      }));
    }
  };

  function openChannel() {
    phase = "features";
    droppedBeforeSend = false;
    try {
      channel = new OvisChannel(transport, path);
    } catch (error) {
      fail(toOvisError(error, "unreachable", "socket_open_failed"), true);
      return;
    }
    const own = channel;
    own.subscribe({
      frame: frame => { if (channel === own) handleMessage(frame); },
      closed: () => { if (channel === own) lost("socket_closed"); },
      error: () => { if (channel === own) lost("socket_error"); },
    });
  }

  openChannel();

  function attach(signal?: AbortSignal) {
    if (disposed || signal?.aborted) return;
    attachRequested = true;
    if (phase === "opened") doAttach();
  }

  function send(message: string, signal?: AbortSignal): Promise<TerminalSendResult> {
    if (typeof paneId !== "string" || !paneId.trim()) {
      return Promise.reject(new OvisError({ kind: "usage", code: "missing_pane_id", message: "sessions.send requires a pane id." }));
    }
    if (typeof message !== "string" || !message.trim()) {
      return Promise.reject(new OvisError({ kind: "usage", code: "invalid_message", message: "A chat message must contain text." }));
    }
    if (target !== undefined && (!target || target.machineId !== (machineId ?? "local") || target.paneId !== paneId ||
        typeof target.binding !== "string" || !target.binding)) {
      return Promise.reject(new OvisError({ kind: "conflict", code: "pending_target_changed", message: "Use a target from sessions.list on this machine and pane." }));
    }
    if (disposed || signal?.aborted) {
      return Promise.reject(new OvisError({ kind: "timeout", code: "aborted", message: "The send was aborted." }));
    }
    if (permanentFailure) {
      const error = permanentFailure;
      permanentFailure = undefined;
      return Promise.reject(error);
    }
    const text = withoutTrailingBreaks(message).replace(/\r\n?/g, "\n");
    return new Promise<TerminalSendResult>((resolve, reject) => {
      sendResolve = resolve;
      sendReject = reject;
      pendingText = text;
      sendSignal = signal;
      attachRequested = true;
      signal?.addEventListener("abort", onAbort, { once: true });
      deadline = setTimeout(() => lost("timeout"), 15_000);
      if (droppedBeforeSend) {
        openChannel();
        if (phase === "done") return;
      }
      if (phase === "opened") doAttach();
      else if (phase === "attached") dispatchSubmit();
    });
  }

  function dispose() {
    if (disposed) return;
    disposed = true;
    phase = "done";
    cleanupChannel();
    const reject = sendReject;
    sendResolve = sendReject = pendingText = sendSignal = undefined;
    if (reject) {
      reject(new OvisError({ kind: "timeout", code: "aborted", message: "The send was aborted." }));
    }
  }

  return { attach, send, dispose };
}
