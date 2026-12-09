import { Bar, BarChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { usd } from "../lib/format";
import { useCost } from "../lib/queries";
import { isEnv } from "../lib/format";
import { ENV_COLOR, ErrorState, Panel, Skeleton, Stat } from "../components/ui";

const GUARDRAILS = [
  "Zero-spend budget emails on the first cent of actual spend, plus a $1 monthly budget.",
  "Only t3.micro can be launched; the apply role denies NAT gateways, Elastic IPs, RDS, Secrets Manager and KMS keys.",
  "Dev and staging are destroyed nightly; the janitor fails loudly if anything chargeable is left.",
  "No load balancer unless demo mode is switched on for an hour.",
  "Cost Explorer is off: each call costs $0.01. Estimates use the free Price List and Free Tier APIs.",
];

export default function Cost() {
  const { data, isPending, error, refetch } = useCost();
  if (isPending)
    return (
      <Panel>
        <Skeleton rows={6} />
      </Panel>
    );
  if (error) return <ErrorState error={error} onRetry={() => refetch()} />;

  const ft = data.freeTier && "percent" in data.freeTier ? data.freeTier : null;
  const rows = Object.entries(data.estimate.byEnv).map(([env, c]) => ({ env, EC2: c.ec2, "Public IPv4": c.ipv4, EBS: c.ebs, ALB: c.alb }));

  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-semibold tracking-tight">Cost</h1>
      <Panel>
        <div className="grid grid-cols-2 gap-6 lg:grid-cols-4">
          <Stat label="Estimated run-rate" value={`${usd(data.estimate.monthly)}/mo`} sub={`${usd(data.estimate.hourly, 4)} per hour, list price`} />
          <Stat label="Per day" value={usd(data.estimate.daily)} sub="if nothing changes" />
          <Stat
            label="EC2 free-tier hours used"
            value={ft ? `${ft.used} of ${ft.limit}` : "unavailable"}
            sub={ft ? `${ft.percent}% this month` : "Free Tier API not reachable"}
            tone={ft ? (ft.level === "ok" ? undefined : ft.level === "warning" ? "warn" : "bad") : undefined}
          />
          <Stat
            label="Month-end forecast"
            value={ft ? `${ft.forecastPercent}%` : "?"}
            sub={ft && ft.forecastPercent > 100 ? "Over the free hours: stop a non-prod env" : "of the 750 free hours"}
            tone={ft && ft.forecastPercent > 100 ? "bad" : ft && ft.forecastPercent > 90 ? "warn" : undefined}
          />
        </div>
        <p className="mt-5 max-w-[75ch] text-xs text-faint">
          On a legacy free-tier account, usage inside the free limits is billed at $0 and the run-rate above is what it would cost without
          them. On the newer free plan it is drawn from credits instead.
        </p>
      </Panel>

      <div className="grid gap-6 lg:grid-cols-[3fr_2fr]">
        <Panel title="Monthly run-rate by environment">
          {rows.length === 0 ? (
            <p className="text-sm text-muted">Nothing is running.</p>
          ) : (
            <div className="h-64">
              <ResponsiveContainer>
                <BarChart data={rows} layout="vertical" margin={{ left: 8, right: 16 }}>
                  <CartesianGrid stroke="var(--color-line)" horizontal={false} />
                  <XAxis type="number" tickFormatter={(v) => `$${v}`} tick={{ fill: "var(--color-faint)", fontSize: 12 }} stroke="var(--color-line)" />
                  <YAxis
                    type="category"
                    dataKey="env"
                    width={64}
                    tick={({ x, y, payload }) => (
                      <text x={x} y={y} dy={4} textAnchor="end" fontSize={12} fill={isEnv(payload.value) ? ENV_COLOR[payload.value] : "var(--color-muted)"}>
                        {payload.value}
                      </text>
                    )}
                    stroke="var(--color-line)"
                  />
                  <Tooltip
                    cursor={{ fill: "var(--color-raised)" }}
                    contentStyle={{ background: "var(--color-panel)", border: "1px solid var(--color-line)", borderRadius: 8, fontSize: 12 }}
                    formatter={(v) => usd(Number(v))}
                  />
                  <Bar isAnimationActive={false} dataKey="EC2" stackId="c" fill="#818cf8" />
                  <Bar isAnimationActive={false} dataKey="Public IPv4" stackId="c" fill="#38bdf8" />
                  <Bar isAnimationActive={false} dataKey="EBS" stackId="c" fill="#a3a3a3" />
                  <Bar isAnimationActive={false} dataKey="ALB" stackId="c" fill="#f59e0b" />
                </BarChart>
              </ResponsiveContainer>
            </div>
          )}
        </Panel>
        <Panel title="Guardrails in place">
          <ul className="space-y-2.5 text-sm text-muted">
            {GUARDRAILS.map((g) => (
              <li key={g} className="flex gap-2">
                <span className="mt-2 size-1.5 shrink-0 rounded-full bg-ok" aria-hidden />
                {g}
              </li>
            ))}
          </ul>
        </Panel>
      </div>
    </div>
  );
}
