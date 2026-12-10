import { githubUrl } from "../lib/api";
import { parseDeployMark } from "../lib/format";
import { useReleases } from "../lib/queries";
import { ENVS, type Release } from "../lib/types";
import { Empty, ErrorState, LinkButton, Mono, Panel, Skeleton, StatusDot, Time } from "../components/ui";

function EnvCell({ r, env }: { r: Release; env: (typeof ENVS)[number] }) {
  const mark = parseDeployMark(r[`deployed_${env}` as const]);
  if (!mark) return <span className="text-faint">not deployed</span>;
  return <StatusDot tone={mark.ok ? "ok" : "bad"} label={mark.ok ? "deployed" : "failed, rolled back"} />;
}

export default function Releases() {
  const { data, isPending, error, refetch } = useReleases();
  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-semibold tracking-tight">Releases and rollback</h1>
      <p className="max-w-[70ch] text-sm text-muted">
        Every build is kept in S3 (last 10 versions). Rolling back redeploys an earlier release through the same health checks. A failed
        validation or a firing alarm rolls back automatically; to roll back by hand, copy a release and run the Rollback workflow.
        Prod still needs a reviewer.
      </p>
      <Panel
        title="Release registry"
        action={
          <LinkButton primary href={githubUrl("/actions/workflows/rollback.yml")}>
            Open Rollback workflow
          </LinkButton>
        }
      >
        {isPending ? (
          <Skeleton rows={5} />
        ) : error ? (
          <ErrorState error={error} onRetry={() => refetch()} />
        ) : data.releases.length === 0 ? (
          <Empty>No releases yet. The first push to main builds one.</Empty>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-left text-sm">
              <thead className="text-xs text-muted">
                <tr className="border-b border-line">
                  <th className="py-2 pr-4 font-medium">Release</th>
                  <th className="py-2 pr-4 font-medium">Built</th>
                  {ENVS.map((e) => (
                    <th key={e} className="py-2 pr-4 font-medium">
                      {e}
                    </th>
                  ))}
                  <th className="py-2 font-medium">Build run</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-line">
                {data.releases.map((r, i) => (
                  <tr key={r.sha}>
                    <td className="py-3 pr-4">
                      <Mono copy>{r.sha}</Mono>
                      {i === 0 && <span className="ml-2 rounded bg-accent/20 px-1.5 py-0.5 text-xs text-accent">latest</span>}
                    </td>
                    <td className="py-3 pr-4 text-muted">
                      <Time iso={r.created_at} />
                    </td>
                    {ENVS.map((e) => (
                      <td key={e} className="py-3 pr-4">
                        <EnvCell r={r} env={e} />
                      </td>
                    ))}
                    <td className="py-3">
                      <a className="text-accent hover:underline" href={githubUrl(`/actions/runs/${r.run_id}`)} target="_blank" rel="noreferrer">
                        #{r.run_id}
                      </a>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Panel>
    </div>
  );
}
