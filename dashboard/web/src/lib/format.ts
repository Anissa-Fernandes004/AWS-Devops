import type { Env } from "./types";

export function relativeTime(iso: string, now: Date = new Date()): string {
  const diff = (now.getTime() - new Date(iso).getTime()) / 1000;
  const abs = Math.abs(diff);
  const fmt = (n: number, unit: string) => `${n} ${unit}${n === 1 ? "" : "s"}`;
  let text: string;
  if (abs < 45) text = "just now";
  else if (abs < 3600) text = fmt(Math.round(abs / 60), "minute");
  else if (abs < 86400) text = fmt(Math.round(abs / 3600), "hour");
  else text = fmt(Math.round(abs / 86400), "day");
  if (text === "just now") return text;
  return diff >= 0 ? `${text} ago` : `in ${text}`;
}

export function absoluteTime(iso: string): string {
  return new Date(iso).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });
}

export function clockTime(iso: string): string {
  return new Date(iso).toLocaleTimeString(undefined, { hour: "2-digit", minute: "2-digit" });
}

export function duration(startIso: string, endIso: string | null | undefined): string {
  if (!endIso) return "running";
  const s = Math.max(0, Math.round((new Date(endIso).getTime() - new Date(startIso).getTime()) / 1000));
  if (s < 60) return `${s}s`;
  const m = Math.floor(s / 60);
  return `${m}m ${String(s % 60).padStart(2, "0")}s`;
}

export function usd(n: number, digits = 2): string {
  return `$${n.toFixed(digits)}`;
}

export function bytes(n: number): string {
  const units = ["B", "KB", "MB", "GB"];
  let i = 0;
  let v = n;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  return `${v.toFixed(v < 10 && i > 0 ? 1 : 0)} ${units[i]}`;
}

/** "builds/9f8e7d6.zip" -> "9f8e7d6" */
export function shaFromKey(key: string | undefined | null): string | null {
  const m = key?.match(/([0-9a-f]{7,40})\.zip$/);
  return m ? m[1] : null;
}

/** Release registry value "<deploy id>:Succeeded" (SSM) or ":success" (CodeDeploy) -> { id, ok } */
export function parseDeployMark(mark: string | undefined): { id: string; ok: boolean } | null {
  if (!mark) return null;
  const idx = mark.lastIndexOf(":");
  if (idx < 0) return { id: mark, ok: true };
  return { id: mark.slice(0, idx), ok: /^(success|succeeded)$/i.test(mark.slice(idx + 1)) };
}

export const ENV_LABEL: Record<Env, string> = { dev: "dev", staging: "staging", prod: "prod" };

export function isEnv(v: string | null | undefined): v is Env {
  return v === "dev" || v === "staging" || v === "prod";
}
