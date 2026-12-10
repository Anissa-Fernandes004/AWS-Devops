import { CartesianGrid, Line, LineChart, ReferenceLine, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { bytes, clockTime } from "../lib/format";
import { useScaling } from "../lib/queries";
import { useRoute } from "../lib/router";
import type { Point } from "../lib/types";
import { ENV_COLOR, EnvChip, ErrorState, Panel, Skeleton, Time } from "../components/ui";

const AXIS = { stroke: "var(--color-faint)", fontSize: 12 };
const TOOLTIP = { contentStyle: { background: "var(--color-panel)", border: "1px solid var(--color-line)", borderRadius: 8, fontSize: 12 } };

function merge(series: Record<string, Point[] | undefined>) {
  const rows = new Map<string, Record<string, number | string>>();
  for (const [k, pts] of Object.entries(series)) for (const p of pts ?? []) rows.set(p.t, { ...(rows.get(p.t) ?? { t: p.t }), [k]: p.v });
  return [...rows.values()].sort((a, b) => String(a.t).localeCompare(String(b.t)));
}

export default function Scaling() {
  const { env } = useRoute();
  const { data, isPending, error, refetch } = useScaling(env);
  const color = ENV_COLOR[env];

  return (
    <div className="space-y-6">
      <h1 className="flex items-center gap-3 text-2xl font-semibold tracking-tight">
        Scaling <EnvChip env={env} />
      </h1>
      <p className="max-w-[70ch] text-sm text-muted">
        Target tracking keeps average CPU near 50% and scales on network traffic too. Instances are added within the ASG maximum and removed
        once load drops; the last three hours are shown. CPU and network are 5-minute basic metrics, capacity is 1-minute.
      </p>
      {isPending ? (
        <Panel>
          <Skeleton rows={6} />
        </Panel>
      ) : error ? (
        <ErrorState error={error} onRetry={() => refetch()} />
      ) : (
        <>
          <Panel env={env} title="Capacity and CPU">
            <div className="h-72">
              <ResponsiveContainer>
                <LineChart data={merge({ desired: data.series.desired, inService: data.series.inService, cpu: data.series.cpu })} margin={{ right: 16 }}>
                  <CartesianGrid stroke="var(--color-line)" vertical={false} />
                  <XAxis dataKey="t" tickFormatter={clockTime} tick={AXIS} stroke="var(--color-line)" minTickGap={40} />
                  <YAxis yAxisId="n" allowDecimals={false} domain={[0, 3]} tick={AXIS} stroke="var(--color-line)" width={28} />
                  <YAxis yAxisId="cpu" orientation="right" domain={[0, 100]} unit="%" tick={AXIS} stroke="var(--color-line)" width={44} />
                  <Tooltip {...TOOLTIP} labelFormatter={(l) => clockTime(String(l))} />
                  <ReferenceLine yAxisId="cpu" y={50} stroke="var(--color-muted)" strokeDasharray="4 4" label={{ value: "CPU target 50%", fill: "var(--color-muted)", fontSize: 11, position: "insideTopRight" }} />
                  <Line isAnimationActive={false} yAxisId="n" type="stepAfter" dataKey="desired" name="Desired" stroke={color} strokeWidth={2} dot={false} connectNulls />
                  <Line isAnimationActive={false} yAxisId="n" type="stepAfter" dataKey="inService" name="In service" stroke="var(--color-ink)" strokeWidth={1.5} strokeDasharray="2 3" dot={false} connectNulls />
                  <Line isAnimationActive={false} yAxisId="cpu" type="monotone" dataKey="cpu" name="CPU %" stroke="var(--color-info)" strokeWidth={1.5} dot={false} connectNulls />
                </LineChart>
              </ResponsiveContainer>
            </div>
          </Panel>
          <div className="grid gap-6 lg:grid-cols-2">
            <Panel title="Network in per instance">
              <div className="h-56">
                <ResponsiveContainer>
                  <LineChart data={merge({ networkIn: data.series.networkIn })} margin={{ right: 16 }}>
                    <CartesianGrid stroke="var(--color-line)" vertical={false} />
                    <XAxis dataKey="t" tickFormatter={clockTime} tick={AXIS} stroke="var(--color-line)" minTickGap={40} />
                    <YAxis tickFormatter={(v) => bytes(Number(v))} tick={AXIS} stroke="var(--color-line)" width={64} />
                    <Tooltip {...TOOLTIP} labelFormatter={(l) => clockTime(String(l))} formatter={(v) => bytes(Number(v))} />
                    <Line isAnimationActive={false} type="monotone" dataKey="networkIn" name="Network in" stroke="var(--color-info)" strokeWidth={1.5} dot={false} />
                  </LineChart>
                </ResponsiveContainer>
              </div>
            </Panel>
            <Panel title="Scaling activity">
              {data.activities.length === 0 ? (
                <p className="text-sm text-muted">No scaling events in the last three hours.</p>
              ) : (
                <ul className="divide-y divide-line">
                  {data.activities.map((a) => (
                    <li key={a.t + a.description} className="py-2.5 text-sm">
                      <p>{a.description}</p>
                      <p className="mt-0.5 text-xs text-faint">
                        <Time iso={a.t} />, {a.cause}
                      </p>
                    </li>
                  ))}
                </ul>
              )}
            </Panel>
          </div>
        </>
      )}
    </div>
  );
}
