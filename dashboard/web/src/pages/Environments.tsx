import { githubUrl } from "../lib/api";
import { shaFromKey } from "../lib/format";
import { useDeployments, useTopology } from "../lib/queries";
import { ENVS, type Env } from "../lib/types";
import { EnvChip, ErrorState, LinkButton, Mono, Panel, Skeleton, StatusDot } from "../components/ui";

const MATRIX: Record<Env, { cidr: string; capacity: string; deploy: string; gate: string; rate: string; lifetime: string }> = {
  dev: { cidr: "10.10.0.0/16", capacity: "1 / 1 / 2", deploy: "All at once", gate: "automatic", rate: "off", lifetime: "on demand, 4 h" },
  staging: { cidr: "10.20.0.0/16", capacity: "1 / 1 / 2", deploy: "One at a time", gate: "automatic", rate: "20 req/s", lifetime: "on demand, 4 h" },
  prod: { cidr: "10.30.0.0/16", capacity: "1 / 1 / 3", deploy: "One at a time, alarms", gate: "required reviewer", rate: "10 req/s", lifetime: "always on" },
};

function EnvRow({ env }: { env: Env }) {
  const topo = useTopology(env);
  const deps = useDeployments(env);
  const m = MATRIX[env];
  const state = topo.data?.state;
  const sha = shaFromKey(deps.data?.deployments.find((d) => d.status === "Succeeded")?.key);
  return (
    <Panel env={env} title={<EnvChip env={env} active={state !== "destroyed"} />}>
      {topo.isPending ? (
        <Skeleton />
      ) : topo.error ? (
        <ErrorState error={topo.error} onRetry={() => topo.refetch()} />
      ) : (
        <div className="grid gap-6 lg:grid-cols-[1fr_auto]">
          <dl className="grid grid-cols-2 gap-x-6 gap-y-2 text-sm sm:grid-cols-4">
            <div>
              <dt className="text-muted">State</dt>
              <dd className="mt-1">
                <StatusDot tone={state === "running" ? "ok" : "idle"} label={state === "running" ? "running" : state === "empty" ? "no instances" : "destroyed"} />
              </dd>
            </div>
            <div>
              <dt className="text-muted">Deployed release</dt>
              <dd className="mt-1">{sha ? <Mono>{sha}</Mono> : <span className="text-faint">none</span>}</dd>
            </div>
            <div>
              <dt className="text-muted">Lifetime</dt>
              <dd className="mt-1">{m.lifetime}</dd>
            </div>
            <div>
              <dt className="text-muted">Promotion gate</dt>
              <dd className="mt-1">{m.gate}</dd>
            </div>
            <div>
              <dt className="text-muted">VPC</dt>
              <dd className="mt-1">
                <Mono>{m.cidr}</Mono>
              </dd>
            </div>
            <div>
              <dt className="text-muted">ASG min / desired / max</dt>
              <dd className="mt-1 tabular-nums">{m.capacity}</dd>
            </div>
            <div>
              <dt className="text-muted">Deploy strategy</dt>
              <dd className="mt-1">{m.deploy}</dd>
            </div>
            <div>
              <dt className="text-muted">Rate limit</dt>
              <dd className="mt-1">{m.rate}</dd>
            </div>
          </dl>
          {env !== "prod" && (
            <div className="flex items-start gap-2">
              <LinkButton primary={state === "destroyed"} href={githubUrl("/actions/workflows/terraform.yml")}>
                {state === "destroyed" ? "Spin up" : "Tear down"}
              </LinkButton>
            </div>
          )}
        </div>
      )}
    </Panel>
  );
}

export default function Environments() {
  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-semibold tracking-tight">Environments</h1>
      <p className="max-w-[70ch] text-sm text-muted">
        Prod is the one always-on instance. Dev and staging are created on demand from the Terraform workflow and destroyed every night by the
        janitor, so they cost nothing while you are not using them. Secrets live in SSM Parameter Store under <Mono>/opsdeck/&lt;env&gt;/app</Mono> and are never shown here.
      </p>
      {ENVS.map((env) => (
        <EnvRow key={env} env={env} />
      ))}
    </div>
  );
}
