import type { PullRequestView } from "@ovis/protocol/pull-request";
import { checkDetails, githubUrl, pageFields, plainBody, shortenBody } from "../ipc/pull-details";
import { sanitizeText } from "../model";
import type { PullPage } from "./extensions/github";

const MAX_REVIEW_THREADS = 6;
const MAX_THREAD_BODY_CHARS = 300;

export function viewDetails(view: PullRequestView) {
  const review_threads = (view.threads ?? []).flatMap(thread => {
    const path = sanitizeText(thread.path, 120);
    if (!path) return [];
    const body = shortenBody(plainBody(thread.body), MAX_THREAD_BODY_CHARS);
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
    checks: checkDetails(view.checks),
    threads: view.threads?.length ?? 0,
    ...(review_threads.length > 0 && { review_threads }),
  };
}

export function pageDetails(page: PullPage) {
  return pageFields(typeof page.body === "string" ? page.body : "", page.additions, page.deletions, page.changed_files, page.created_at);
}
