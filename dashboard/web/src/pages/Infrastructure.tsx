import { Background, Controls, MarkerType, ReactFlow, type Edge, type Node } from "@xyflow/react";
import "@xyflow/react/dist/style.css";
import { Globe, Server, Shield, Layers3, X } from "lucide-react";
import { useMemo, useState } from "react";
import { layoutTopology } from "../lib/layout";
import { useTopology } from "../lib/queries";
import { useRoute } from "../lib/router";
import type { TopoNode } from "../lib/types";
import { ENV_COLOR, EnvChip, Empty, ErrorState, LinkButton, Mono, Panel, Skeleton, StatusDot } from "../components/ui";
import { githubUrl } from "../lib/api";

const CONTAINER: Record<string, { border: string; bg: string }> = {
  vpc: { border: "var(--color-line)", bg: "rgba(17,24,39,0.6)" },
  az: { border: "#273449", bg: "rgba(22,31,48,0.5)" },
  subnet: { border: "#2f3d55", bg: "rgba(22,31,48,0.9)" },
};

function NodeLabel({ n }: { n: TopoNode }) {
  if (n.type === "vpc" || n.type === "az" || n.type === "subnet")
    return (
      <div className="absolute top-2 left-3 text-left text-xs text-muted">
        <span className="text-ink">{n.type === "az" ? `Zone ${n.label}` : n.label}</span>
        {typeof n.data.cidr === "string" && <span className="ml-2 font-mono">{n.data.cidr}</span>}
      </div>
    );
  const Icon = n.type === "instance" ? Server : n.type === "igw" ? Globe : n.type === "sg" ? Shield : Layers3;
  const sub =
    n.type === "instance"
      ? `${String(n.data.instanceType ?? "")} · ${String(n.data.publicIp ?? "no public IP")}`
      : n.type === "asg"
        ? `Auto Scaling ${String(n.data.desired)} of max ${String(n.data.max)}`
        : n.type === "sg"
          ? "Security group"
          : "Route 0.0.0.0/0";
  return (
    <div className="flex items-center gap-2.5 text-left">
      <Icon className="size-4 shrink-0 text-muted" aria-hidden />
      <div className="min-w-0">
        <p className="flex items-center gap-1.5 truncate text-[0.8125rem] font-medium text-ink">
          {n.type === "instance" && <StatusDot tone={n.data.status === "healthy" ? "ok" : "warn"} />}
          {n.type === "instance" ? n.id : n.label}
        </p>
        <p className="truncate text-[0.6875rem] text-faint">{sub}</p>
      </div>
    </div>
  );
}

function Drawer({ node, onClose }: { node: TopoNode; onClose: () => void }) {
  return (
    <aside className="absolute inset-y-0 right-0 z-10 w-80 overflow-y-auto border-l border-line bg-panel p-5" aria-label="Resource details">
      <div className="mb-4 flex items-start justify-between gap-2">
        <div>
          <p className="text-xs text-muted">{node.type === "sg" ? "security group" : node.type === "asg" ? "auto scaling group" : node.type}</p>
          <p className="mt-1 break-all font-mono text-sm">{node.id.replace(/^asg:/, "")}</p>
        </div>
        <button type="button" onClick={onClose} aria-label="Close details" className="text-muted hover:text-ink">
          <X className="size-4" />
        </button>
      </div>
      <dl className="space-y-3 text-sm">
        {Object.entries(node.data).map(([k, v]) => (
          <div key={k}>
            <dt className="text-xs text-muted">{k}</dt>
            <dd className="mt-0.5 break-all">{Array.isArray(v) ? v.map((x) => <p key={String(x)}><Mono>{String(x)}</Mono></p>) : <Mono>{String(v)}</Mono>}</dd>
          </div>
        ))}
      </dl>
    </aside>
  );
}

export default function Infrastructure() {
  const { env } = useRoute();
  const { data, isPending, error, refetch } = useTopology(env);
  const [selected, setSelected] = useState<TopoNode | null>(null);

  const { nodes, edges } = useMemo(() => {
    if (!data) return { nodes: [] as Node[], edges: [] as Edge[] };
    const boxes = layoutTopology(data);
    const placed = new Set(boxes.map((b) => b.id));
    const nodes: Node[] = boxes.map((b) => {
      const c = CONTAINER[b.node.type];
      return {
        id: b.id,
        position: { x: b.x, y: b.y },
        parentId: b.parentId,
        extent: b.parentId ? ("parent" as const) : undefined,
        data: { label: <NodeLabel n={b.node} />, topo: b.node },
        draggable: false,
        connectable: false,
        selectable: !c,
        style: {
          width: b.w,
          height: b.h,
          padding: c ? 0 : "10px 12px",
          borderRadius: c ? 14 : 10,
          border: `1px solid ${c ? c.border : b.node.type === "instance" ? ENV_COLOR[env] : "var(--color-line)"}`,
          background: c ? c.bg : "var(--color-raised)",
          color: "var(--color-ink)",
          zIndex: c ? 0 : 1,
        },
      };
    });
    const edges: Edge[] = data.edges
      .filter((e) => placed.has(e.source) && placed.has(e.target) && !e.source.startsWith("sg-"))
      .map((e) => ({
        id: e.id,
        source: e.source,
        target: e.target,
        label: e.label,
        animated: e.label === "0.0.0.0/0",
        style: { stroke: "var(--color-faint)" },
        labelStyle: { fill: "var(--color-muted)", fontSize: 11 },
        labelBgStyle: { fill: "var(--color-bg)" },
        markerEnd: { type: MarkerType.ArrowClosed, color: "var(--color-faint)" },
        zIndex: 2,
      }));
    return { nodes, edges };
  }, [data, env]);

  return (
    <div className="space-y-6">
      <h1 className="flex items-center gap-3 text-2xl font-semibold tracking-tight">
        Infrastructure <EnvChip env={env} />
      </h1>
      <Panel env={env} className="overflow-hidden">
        {isPending ? (
          <Skeleton rows={6} />
        ) : error ? (
          <ErrorState error={error} onRetry={() => refetch()} />
        ) : data.state === "destroyed" ? (
          <Empty action={<LinkButton href={githubUrl("/actions/workflows/terraform.yml")}>Spin up {env} on GitHub</LinkButton>}>
            {env} is destroyed right now, so there is nothing to draw. It costs nothing while it is down.
          </Empty>
        ) : (
          <div className="relative h-[560px]">
            <ReactFlow
              nodes={nodes}
              edges={edges}
              fitView
              fitViewOptions={{ padding: 0.15 }}
              minZoom={0.3}
              proOptions={{ hideAttribution: true }}
              colorMode="dark"
              onNodeClick={(_, n) => {
                const t = (n.data as { topo: TopoNode }).topo;
                if (!CONTAINER[t.type]) setSelected(t);
              }}
              nodesDraggable={false}
            >
              <Background color="#1f2937" gap={24} />
              <Controls showInteractive={false} />
            </ReactFlow>
            {selected && <Drawer node={selected} onClose={() => setSelected(null)} />}
          </div>
        )}
      </Panel>
      <p className="text-sm text-muted">
        Public subnets only: no NAT gateway and no load balancer by default. Port 80 is open to the internet, the exporters only to your IP,
        and there is no SSH (Session Manager instead). Select a resource to see its details.
      </p>
    </div>
  );
}
