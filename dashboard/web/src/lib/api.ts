// Data access with live/snapshot modes (plan.md section 5.9).
// Live: GET ${VITE_API_URL}/api/... (Lambda function URL).
// Snapshot: public/snapshots/<dir>/<name>.json. Used when no API URL is
// configured, when ?mode=snapshot is in the URL, or when the API is unreachable.

import { useSyncExternalStore } from "react";
import type { SnapshotIndex } from "./types";

const API_URL = (import.meta.env.VITE_API_URL ?? "").replace(/\/$/, "");
const BASE = import.meta.env.BASE_URL;

export type SourceState =
  | { mode: "live" }
  | { mode: "snapshot"; reason: "no-api" | "forced" | "api-unreachable"; index: SnapshotIndex | null };

function initialState(): SourceState {
  const forced = new URLSearchParams(window.location.search).get("mode") === "snapshot";
  if (forced) return { mode: "snapshot", reason: "forced", index: null };
  if (!API_URL) return { mode: "snapshot", reason: "no-api", index: null };
  return { mode: "live" };
}

let state: SourceState = initialState();
const listeners = new Set<() => void>();

function setState(next: SourceState) {
  state = next;
  listeners.forEach((l) => l());
}

export function useSource(): SourceState {
  return useSyncExternalStore(
    (l) => {
      listeners.add(l);
      return () => listeners.delete(l);
    },
    () => state,
  );
}

export class ApiError extends Error {
  constructor(
    public code: string,
    message: string,
    public status?: number,
  ) {
    super(message);
  }
}

let indexPromise: Promise<SnapshotIndex> | null = null;

function loadIndex(): Promise<SnapshotIndex> {
  indexPromise ??= fetch(`${BASE}snapshots/index.json`).then(async (r) => {
    if (!r.ok) throw new ApiError("SnapshotMissing", "No snapshot index found in public/snapshots.", r.status);
    const idx = (await r.json()) as SnapshotIndex;
    if (state.mode === "snapshot") setState({ ...state, index: idx });
    return idx;
  });
  return indexPromise;
}

async function fromSnapshot<T>(name: string): Promise<T> {
  const idx = await loadIndex();
  const r = await fetch(`${BASE}snapshots/${idx.dir}/${name}.json`);
  if (!r.ok) throw new ApiError("NotRecorded", `This view was not recorded in the snapshot (${name}).`, r.status);
  return (await r.json()) as T;
}

async function fromApi<T>(path: string): Promise<T> {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 8000);
  try {
    const r = await fetch(`${API_URL}${path}`, { signal: ctrl.signal });
    const body = await r.json().catch(() => ({}));
    if (!r.ok) {
      const err = (body as { error?: { code?: string; message?: string } }).error;
      throw new ApiError(err?.code ?? `HTTP${r.status}`, err?.message ?? r.statusText, r.status);
    }
    return body as T;
  } finally {
    clearTimeout(timer);
  }
}

/** Fetch live data, falling back to the snapshot when the API cannot be reached. */
export async function getData<T>(path: string, snapshotName: string): Promise<T> {
  if (state.mode === "snapshot") return fromSnapshot<T>(snapshotName);
  try {
    return await fromApi<T>(path);
  } catch (e) {
    if (e instanceof ApiError) throw e; // the API answered with an error: show it
    setState({ mode: "snapshot", reason: "api-unreachable", index: null });
    return fromSnapshot<T>(snapshotName);
  }
}

export const GITHUB_REPO = import.meta.env.VITE_GITHUB_REPO ?? "Anissa-Fernandes004/AWS-Devops-Project";
export const githubUrl = (path = "") => `https://github.com/${GITHUB_REPO}${path}`;
