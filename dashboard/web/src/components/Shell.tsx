import type { ReactNode } from "react";
import { Boxes, Coins, GitBranch, Activity, Layers, LayoutDashboard, Gauge, History, Menu } from "lucide-react";
import { useState } from "react";
import { useSource } from "../lib/api";
import { usd } from "../lib/format";
import { useCost } from "../lib/queries";
import { href, type Page, useRoute } from "../lib/router";
import { ENVS } from "../lib/types";
import { ENV_COLOR } from "./ui";

const NAV: { page: Page; label: string; icon: typeof Boxes }[] = [
  { page: "overview", label: "Overview", icon: LayoutDashboard },
  { page: "infrastructure", label: "Infrastructure", icon: Boxes },
  { page: "deployments", label: "Deployments", icon: GitBranch },
  { page: "environments", label: "Environments", icon: Layers },
  { page: "scaling", label: "Scaling", icon: Gauge },
  { page: "observability", label: "Observability", icon: Activity },
  { page: "releases", label: "Releases & rollback", icon: History },
  { page: "cost", label: "Cost", icon: Coins },
];

function SourceBadge() {
  const src = useSource();
  if (src.mode === "live")
    return (
      <span className="inline-flex items-center gap-2 text-sm text-ok">
        <span className="running-pulse size-2 rounded-full bg-ok" /> Live
      </span>
    );
  return (
    <span className="inline-flex items-center gap-2 text-sm text-warn" title={src.index?.note}>
      <span className="size-2 rounded-full bg-warn" /> {src.index?.kind === "recorded" ? "Snapshot" : "Sample data"}
    </span>
  );
}

function CostPill() {
  const { data } = useCost();
  if (!data) return null;
  const ft = data.freeTier && "percent" in data.freeTier ? data.freeTier : null;
  const level = ft?.level ?? "ok";
  const color = level === "danger" ? "var(--color-bad)" : level === "warning" ? "var(--color-warn)" : "var(--color-muted)";
  return (
    <a
      href={href({ page: "cost" })}
      className="hidden rounded-full border px-3 py-1 text-xs tabular-nums md:inline-block"
      style={{ borderColor: level === "ok" ? "var(--color-line)" : color, color }}
      title="Estimated run-rate and EC2 free-tier hours used this month"
    >
      ≈ {usd(data.estimate.daily)}/day{ft ? ` · ${Math.round(ft.percent)}% free hours used` : ""}
    </a>
  );
}

function Banner() {
  const src = useSource();
  if (src.mode === "live") return null;
  const why =
    src.reason === "api-unreachable"
      ? "The OpsDeck API could not be reached, so this page shows the last snapshot."
      : src.reason === "forced"
        ? "Snapshot mode was requested in the URL."
        : "No API is configured for this build.";
  const what =
    src.index?.kind === "recorded"
      ? `Showing data recorded on ${new Date(src.index.recordedAt).toLocaleDateString(undefined, { dateStyle: "long" })}.`
      : "Showing illustrative sample data, not a real AWS account.";
  return (
    <div className="border-b border-warn/30 bg-warn/10 px-6 py-2 text-sm text-warn" role="status">
      {why} {what}
    </div>
  );
}

export function Shell({ children }: { children: ReactNode }) {
  const route = useRoute();
  const [open, setOpen] = useState(false);
  return (
    <div className="flex min-h-full">
      <aside
        className={`fixed inset-y-0 left-0 z-30 w-60 shrink-0 border-r border-line bg-bg p-4 transition-transform lg:static lg:translate-x-0 ${
          open ? "translate-x-0" : "-translate-x-full"
        }`}
      >
        <a href={href({ page: "overview" }, route)} className="mb-8 flex items-center gap-2 px-2 pt-1">
          <span className="grid size-7 place-items-center rounded-lg bg-accent text-sm font-bold text-white">O</span>
          <span className="text-lg font-semibold tracking-tight">OpsDeck</span>
        </a>
        <nav aria-label="Main">
          <ul className="space-y-0.5">
            {NAV.map(({ page, label, icon: Icon }) => {
              const active = route.page === page;
              return (
                <li key={page}>
                  <a
                    href={href({ page }, route)}
                    onClick={() => setOpen(false)}
                    aria-current={active ? "page" : undefined}
                    className={`flex items-center gap-3 rounded-lg px-3 py-2 text-sm ${
                      active ? "bg-raised font-medium text-ink" : "text-muted hover:bg-panel hover:text-ink"
                    }`}
                  >
                    <Icon className="size-4" aria-hidden />
                    {label}
                  </a>
                </li>
              );
            })}
          </ul>
        </nav>
      </aside>
      {open && <div className="fixed inset-0 z-20 bg-black/50 lg:hidden" onClick={() => setOpen(false)} aria-hidden />}

      <div className="flex min-w-0 flex-1 flex-col">
        <header className="sticky top-0 z-10 flex items-center gap-4 border-b border-line bg-bg/95 px-6 py-3 backdrop-blur">
          <button type="button" className="lg:hidden" onClick={() => setOpen(true)} aria-label="Open navigation">
            <Menu className="size-5" />
          </button>
          <div role="radiogroup" aria-label="Environment" className="flex rounded-lg border border-line p-0.5">
            {ENVS.map((env) => {
              const active = route.env === env;
              return (
                <a
                  key={env}
                  role="radio"
                  aria-checked={active}
                  href={href({ env }, route)}
                  className={`rounded-md px-3 py-1 text-sm ${active ? "font-semibold" : "text-muted hover:text-ink"}`}
                  style={active ? { background: `color-mix(in oklab, ${ENV_COLOR[env]} 18%, transparent)`, color: ENV_COLOR[env] } : undefined}
                >
                  {env}
                </a>
              );
            })}
          </div>
          <div className="ml-auto flex items-center gap-5">
            <SourceBadge />
            <CostPill />
          </div>
        </header>
        <Banner />
        <main className="mx-auto w-full max-w-[1400px] flex-1 p-6">{children}</main>
      </div>
    </div>
  );
}
