import type { ReactNode } from "react";
import { AlertTriangle, RotateCw } from "lucide-react";
import { ApiError } from "../lib/api";
import { absoluteTime, relativeTime } from "../lib/format";
import type { Env } from "../lib/types";

export const ENV_COLOR: Record<Env, string> = {
  dev: "var(--color-env-dev)",
  staging: "var(--color-env-staging)",
  prod: "var(--color-env-prod)",
};

export function Panel({ title, action, env, children, className = "" }: { title?: ReactNode; action?: ReactNode; env?: Env; children: ReactNode; className?: string }) {
  return (
    <section
      className={`rounded-[var(--radius-card)] border border-line bg-panel ${className}`}
      style={env ? { borderTop: `3px solid ${ENV_COLOR[env]}` } : undefined}
    >
      {(title || action) && (
        <header className="flex items-center justify-between gap-3 px-5 pt-4">
          {title && <h2 className="text-sm font-semibold text-ink">{title}</h2>}
          {action}
        </header>
      )}
      <div className="p-5 pt-3">{children}</div>
    </section>
  );
}

export function EnvChip({ env, active = true }: { env: Env; active?: boolean }) {
  return (
    <span
      className="inline-flex items-center gap-1.5 rounded-full border px-2 py-0.5 text-xs font-medium"
      style={{ borderColor: active ? ENV_COLOR[env] : "var(--color-line)", color: active ? ENV_COLOR[env] : "var(--color-faint)" }}
    >
      <span className="size-1.5 rounded-full" style={{ background: active ? ENV_COLOR[env] : "var(--color-faint)" }} />
      {env}
    </span>
  );
}

type Tone = "ok" | "warn" | "bad" | "info" | "running" | "idle";
const TONE: Record<Tone, string> = {
  ok: "var(--color-ok)",
  warn: "var(--color-warn)",
  bad: "var(--color-bad)",
  info: "var(--color-info)",
  running: "var(--color-accent)",
  idle: "var(--color-faint)",
};

export function StatusDot({ tone, label }: { tone: Tone; label?: string }) {
  return (
    <span className="inline-flex items-center gap-2">
      <span className={`size-2 rounded-full ${tone === "running" ? "running-pulse" : ""}`} style={{ background: TONE[tone] }} aria-hidden />
      {label && <span className="text-sm">{label}</span>}
    </span>
  );
}

export function deploymentTone(status: string): Tone {
  if (status === "Succeeded") return "ok";
  if (status === "Failed" || status === "Stopped") return "bad";
  if (status === "InProgress" || status === "Baking" || status === "Queued" || status === "Created") return "running";
  return "idle";
}

export function Time({ iso }: { iso: string }) {
  return (
    <time dateTime={iso} title={absoluteTime(iso)} className="whitespace-nowrap">
      {relativeTime(iso)}
    </time>
  );
}

export function Mono({ children, copy }: { children: string; copy?: boolean }) {
  return (
    <span className="group inline-flex items-center gap-1 font-mono text-[0.8125rem] text-ink">
      {children}
      {copy && (
        <button
          type="button"
          onClick={() => navigator.clipboard?.writeText(children)}
          className="text-faint opacity-0 transition-opacity group-hover:opacity-100 focus-visible:opacity-100"
          aria-label={`Copy ${children}`}
          title="Copy"
        >
          ⧉
        </button>
      )}
    </span>
  );
}

export function Skeleton({ rows = 3 }: { rows?: number }) {
  return (
    <div className="space-y-2" aria-busy="true" aria-label="Loading">
      {Array.from({ length: rows }, (_, i) => (
        <div key={i} className="h-4 animate-pulse rounded bg-raised" style={{ width: `${90 - i * 12}%` }} />
      ))}
    </div>
  );
}

export function ErrorState({ error, onRetry }: { error: unknown; onRetry?: () => void }) {
  const code = error instanceof ApiError ? error.code : "Error";
  const message = error instanceof Error ? error.message : String(error);
  if (code === "NotRecorded") return <Empty>{message} Record a live demo with npm run snapshot to fill it.</Empty>;
  return (
    <div role="alert" className="flex items-start gap-3 rounded-lg border border-bad/40 bg-bad/10 p-3 text-sm">
      <AlertTriangle className="mt-0.5 size-4 shrink-0 text-bad" />
      <div className="flex-1">
        <p className="font-mono text-xs text-bad">{code}</p>
        <p className="text-ink">{message}</p>
      </div>
      {onRetry && (
        <button type="button" onClick={onRetry} className="inline-flex items-center gap-1 text-muted hover:text-ink">
          <RotateCw className="size-3.5" /> Retry
        </button>
      )}
    </div>
  );
}

export function Empty({ children, action }: { children: ReactNode; action?: ReactNode }) {
  return (
    <div className="flex flex-col items-start gap-3 rounded-lg border border-dashed border-line p-4 text-sm text-muted">
      <p>{children}</p>
      {action}
    </div>
  );
}

export function LinkButton({ href, children, primary = false }: { href: string; children: ReactNode; primary?: boolean }) {
  return (
    <a
      href={href}
      target={href.startsWith("http") ? "_blank" : undefined}
      rel="noreferrer"
      className={`inline-flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-sm font-medium ${
        primary ? "bg-accent text-white hover:bg-accent/90" : "border border-line text-ink hover:bg-raised"
      }`}
    >
      {children}
    </a>
  );
}

export function Stat({ label, value, sub, tone }: { label: string; value: ReactNode; sub?: ReactNode; tone?: Tone }) {
  return (
    <div>
      <p className="text-xs text-muted">{label}</p>
      <p className="mt-1 text-2xl font-semibold tabular-nums" style={tone ? { color: TONE[tone] } : undefined}>
        {value}
      </p>
      {sub && <p className="mt-0.5 text-xs text-faint">{sub}</p>}
    </div>
  );
}
