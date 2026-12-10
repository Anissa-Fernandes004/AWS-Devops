import { Mono, Panel } from "../components/ui";

const ALERTS = [
  { name: "InstanceDown", when: "an exporter stops answering for 3 minutes", severity: "critical" },
  { name: "HighCPU", when: "CPU stays above 85% for 10 minutes", severity: "warning" },
  { name: "DiskFill", when: "the root disk drops under 15% free", severity: "warning" },
  { name: "NginxNotAccepting", when: "Nginx accepts no connections for 15 minutes", severity: "info" },
];

export default function Observability() {
  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-semibold tracking-tight">Observability</h1>
      <p className="max-w-[70ch] text-sm text-muted">
        Prometheus, Alertmanager and Grafana run on your laptop with Docker, so monitoring adds nothing to the AWS bill. Prometheus finds
        every OpsDeck instance by its tags and labels each series with its environment.
      </p>
      <div className="grid gap-6 lg:grid-cols-2">
        <Panel title="Start the stack">
          <pre className="overflow-x-auto rounded-lg bg-bg p-4 font-mono text-[0.8125rem] leading-relaxed text-ink">
            {"cd observability\ndocker compose up -d"}
          </pre>
          <ul className="mt-4 space-y-1.5 text-sm">
            <li>
              <a className="text-accent hover:underline" href="http://localhost:3000/d/opsdeck-overview" target="_blank" rel="noreferrer">
                Grafana: OpsDeck Overview
              </a>
            </li>
            <li>
              <a className="text-accent hover:underline" href="http://localhost:9090/targets" target="_blank" rel="noreferrer">
                Prometheus targets
              </a>
            </li>
            <li>
              <a className="text-accent hover:underline" href="http://localhost:9093" target="_blank" rel="noreferrer">
                Alertmanager
              </a>
            </li>
          </ul>
          <p className="mt-4 text-xs text-faint">
            Needs a read-only AWS profile named <Mono>opsdeck-readonly</Mono>, and your current IP in <Mono>admin_cidr</Mono> so the
            security group lets the scrapes through.
          </p>
        </Panel>
        <Panel title="Alert rules">
          <ul className="divide-y divide-line">
            {ALERTS.map((a) => (
              <li key={a.name} className="flex items-baseline justify-between gap-4 py-2.5 text-sm">
                <span>
                  <Mono>{a.name}</Mono>
                  <span className="ml-2 text-muted">fires when {a.when}</span>
                </span>
                <span className={a.severity === "critical" ? "text-bad" : a.severity === "warning" ? "text-warn" : "text-info"}>{a.severity}</span>
              </li>
            ))}
          </ul>
        </Panel>
      </div>
    </div>
  );
}
