import { githubUrl } from "../lib/api";
import { duration, shaFromKey } from "../lib/format";
import { useDeployments } from "../lib/queries";
import { useRoute } from "../lib/router";
import { EnvChip, Empty, ErrorState, LinkButton, Mono, Panel, Skeleton, StatusDot, Time, deploymentTone } from "../components/ui";

export default function Deployments() {
  const { env } = useRoute();
  const { data, isPending, error, refetch } = useDeployments(env);

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <h1 className="flex items-center gap-3 text-2xl font-semibold tracking-tight">
          Deployments <EnvChip env={env} />
        </h1>
        <LinkButton href={githubUrl("/actions/workflows/deploy.yml")}>Pipeline runs on GitHub</LinkButton>
      </div>
      <Panel env={env}>
        {isPending ? (
          <Skeleton rows={5} />
        ) : error ? (
          <ErrorState error={error} onRetry={() => refetch()} />
        ) : data.deployments.length === 0 ? (
          <Empty>No CodeDeploy deployments for {env}. It may be destroyed; spin it up from the Environments page.</Empty>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-left text-sm">
              <thead className="text-xs text-muted">
                <tr className="border-b border-line">
                  <th className="py-2 pr-4 font-medium">Status</th>
                  <th className="py-2 pr-4 font-medium">Release</th>
                  <th className="py-2 pr-4 font-medium">Started</th>
                  <th className="py-2 pr-4 font-medium">Duration</th>
                  <th className="py-2 pr-4 font-medium">Deployment</th>
                  <th className="py-2 font-medium">Notes</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-line">
                {data.deployments.map((d) => (
                  <tr key={d.id} className="align-top">
                    <td className="py-3 pr-4">
                      <StatusDot tone={deploymentTone(d.status)} label={d.status} />
                    </td>
                    <td className="py-3 pr-4">
                      <Mono copy>{shaFromKey(d.key) ?? "?"}</Mono>
                    </td>
                    <td className="py-3 pr-4 text-muted">
                      <Time iso={d.createdAt} />
                    </td>
                    <td className="py-3 pr-4 tabular-nums text-muted">{duration(d.createdAt, d.completedAt)}</td>
                    <td className="py-3 pr-4">
                      <Mono copy>{d.id}</Mono>
                    </td>
                    <td className="py-3 text-muted">
                      {d.error && <p className="text-bad">{d.error}</p>}
                      {d.rollbackOf && (
                        <p>
                          Automatic rollback of <Mono>{d.rollbackOf}</Mono>
                        </p>
                      )}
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
