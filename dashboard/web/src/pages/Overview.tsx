import { Check, Circle, Clock, X } from "lucide-react";
import type { ReactNode } from "react";
import { githubUrl } from "../lib/api";
import { clockTime, parseDeployMark, shaFromKey } from "../lib/format";
import { useDeployments, useReleases, useScaling, useTopology } from "../lib/queries";
import { href, useRoute } from "../lib/router";
import { ENVS, type Env, type Release } from "../lib/types";
import { ENV_COLOR, EnvChip, ErrorState, LinkButton, Mono, Panel, Skeleton, StatusDot, Time, deploymentTone } from "../components/ui";

function EnvCard({ env }: { env: Env }) {
  const route = useRoute();
  const topo = useTopology(env);
  const deps = useDeployments(env);
  const instances = topo.data?.nodes.filter((n) => n.type === "instance") ?? [];
  const asg = topo.data?.nodes.find((n) => n.type === "asg");
  const lastOk = deps.data?.deployments.find((d) => d.status === "Succeeded");
  const destroyed = topo.data?.state === "destroyed";

  return (
    <Panel env={env} title={<EnvChip env={env} active={!destroyed} />} className={destroyed ? "opacity-70" : ""}>
      {topo.isPending ? (
        <Skeleton />
      ) : topo.error ? (
        <ErrorState error={topo.error} onRetry={() => topo.refetch()} />
      ) : destroyed ? (
        <div className="space-y-3">
          <p className="text-sm text-muted">Not running. Nothing is billed for this environment.</p>
          <LinkButton href={githubUrl("/actions/workflows/terraform.yml")}>Spin up on GitHub</LinkButton>
        </div>
      ) : (
        <dl className="grid grid-cols-2 gap-y-3 text-sm">
          <dt className="text-muted">Deployed</dt>
          <dd>{lastOk ? <Mono>{shaFromKey(lastOk.key) ?? "unknown"}</Mono> : <span className="text-faint">nothing yet</span>}</dd>
          <dt className="text-muted">Instances</dt>
          <dd>
            <StatusDot tone={instances.every((i) => i.data.status === "healthy") ? "ok" : "warn"} label={`${instances.length} healthy`} />
          </dd>
          <dt className="text-muted">Capacity</dt>
          <dd className="tabular-nums">
            {String(asg?.data.desired ?? "?")} of max {String(asg?.data.max ?? "?")}
          </dd>
          <dt className="text-muted">Lifetime</dt>
          <dd>{env === "prod" ? "always on" : "4 h, then destroyed"}</dd>
          <dd className="col-span-2 pt-1">
            <a className="text-sm text-accent hover:underline" href={href({ page: "infrastructure", env }, route)}>
              View topology
            </a>
          </dd>
        </dl>
      )}
    </Panel>
  );
}

type StepState = "done" | "failed" | "waiting" | "skipped";

function Step({ label, state, env, detail }: { label: string; state: StepState; env?: Env; detail?: ReactNode }) {
  const color = env ? ENV_COLOR[env] : "var(--color-accent)";
  const icon =
    state === "done" ? <Check className="size-4" /> : state === "failed" ? <X className="size-4" /> : state === "waiting" ? <Clock className="size-4" /> : <Circle className="size-3" />;
  const bg = state === "done" ? color : state === "failed" ? "var(--color-bad)" : "transparent";
  return (
    <li className="flex min-w-0 flex-1 flex-col items-center gap-2 text-center">
      <span
        className="grid size-9 place-items-center rounded-full border-2"
        style={{ borderColor: state === "failed" ? "var(--color-bad)" : state === "skipped" ? "var(--color-line)" : color, background: bg, color: state === "done" || state === "failed" ? "#0b0f17" : color }}
      >
        {icon}
      </span>
      <span className="text-sm font-medium">{label}</span>
      <span className="text-xs text-faint">{detail}</span>
    </li>
  );
}

function stepFor(r: Release, env: Env): StepState {
  const mark = parseDeployMark(r[`deployed_${env}` as const]);
  if (!mark) return "skipped";
  return mark.ok ? "done" : "failed";
}

function LatestRelease() {
  const { data, isPending, error, refetch } = useReleases();
  if (isPending) return <Skeleton rows={2} />;
  if (error) return <ErrorState error={error} onRetry={() => refetch()} />;
  const r = data.releases[0];
  if (!r) return <p className="text-sm text-muted">No release has been built yet. Push to main to start the first one.</p>;
  const staging = stepFor(r, "staging");
  const prod = stepFor(r, "prod");
  const approval: StepState = prod !== "skipped" ? "done" : staging === "done" ? "waiting" : "skipped";
  return (
    <div className="space-y-5">
      <p className="text-sm text-muted">
        Release <Mono copy>{r.sha}</Mono> built <Time iso={r.created_at} />
      </p>
      <ol className="relative flex items-start" aria-label="Promotion pipeline">
        <div className="absolute top-[18px] right-[10%] left-[10%] h-px bg-line" aria-hidden />
        <Step label="Build" state="done" detail="zip in S3" />
        <Step label="Dev" env="dev" state={stepFor(r, "dev")} detail={stepFor(r, "dev") === "skipped" ? "env down" : undefined} />
        <Step label="Staging" env="staging" state={staging} />
        <Step label="Approval" state={approval} detail={approval === "waiting" ? "needs reviewer" : undefined} />
        <Step label="Prod" env="prod" state={prod} />
      </ol>
      {approval === "waiting" && (
        <LinkButton primary href={githubUrl(`/actions/runs/${r.run_id}`)}>
          Review and approve on GitHub
        </LinkButton>
      )}
    </div>
  );
}

function Activity() {
  const scaling = useScaling("prod");
  const prod = useDeployments("prod");
  const staging = useDeployments("staging");
  const items = [
    ...(scaling.data?.activities ?? []).map((a) => ({ t: a.t, env: "prod" as Env, text: a.description, tone: "info" as const })),
    ...(["prod", "staging"] as const).flatMap((env, i) =>
      ([prod, staging][i].data?.deployments ?? []).map((d) => ({
        t: d.createdAt,
        env,
        text: `${d.rollbackOf ? "Rollback to" : "Deploy"} ${shaFromKey(d.key) ?? d.id}: ${d.status.toLowerCase()}`,
        tone: deploymentTone(d.status),
      })),
    ),
  ]
    .sort((a, b) => b.t.localeCompare(a.t))
    .slice(0, 8);
  if (scaling.isPending && prod.isPending) return <Skeleton rows={4} />;
  if (!items.length) return <p className="text-sm text-muted">No activity yet.</p>;
  return (
    <ul className="divide-y divide-line">
      {items.map((it, i) => (
        <li key={i} className="flex items-center gap-3 py-2 text-sm">
          <time className="w-12 shrink-0 font-mono text-xs text-faint" dateTime={it.t}>
            {clockTime(it.t)}
          </time>
          <EnvChip env={it.env} />
          <span className="min-w-0 truncate">{it.text}</span>
          <span className="ml-auto">
            <StatusDot tone={it.tone} />
          </span>
        </li>
      ))}
    </ul>
  );
}

export default function Overview() {
  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-semibold tracking-tight">Overview</h1>
      <Panel title="Latest release">
        <LatestRelease />
      </Panel>
      <div className="grid gap-6 md:grid-cols-3">
        {ENVS.map((env) => (
          <EnvCard key={env} env={env} />
        ))}
      </div>
      <Panel title="Recent activity">
        <Activity />
      </Panel>
    </div>
  );
}
