export type Env = "dev" | "staging" | "prod";
export const ENVS: Env[] = ["dev", "staging", "prod"];

export interface TopoNode {
  id: string;
  type: "vpc" | "az" | "subnet" | "instance" | "igw" | "asg" | "sg";
  label: string;
  parent?: string;
  data: Record<string, unknown>;
}

export interface TopoEdge {
  id: string;
  source: string;
  target: string;
  label?: string;
}

export interface Topology {
  env: Env;
  nodes: TopoNode[];
  edges: TopoEdge[];
  state: "running" | "empty" | "destroyed";
}

export interface Deployment {
  id: string;
  status: "Created" | "Queued" | "InProgress" | "Baking" | "Succeeded" | "Failed" | "Stopped" | "Ready";
  createdAt: string;
  completedAt: string | null;
  creator?: string;
  key?: string;
  version?: string;
  rollbackOf?: string | null;
  error?: string | null;
}

export interface Deployments {
  env: Env;
  deployments: Deployment[];
}

export interface Releases {
  releases: Release[];
}

export interface Release {
  sha: string;
  s3_key: string;
  run_id: string;
  created_at: string;
  status: string;
  deployed_dev?: string;
  deployed_staging?: string;
  deployed_prod?: string;
}

export interface Point {
  t: string;
  v: number;
}

export interface Scaling {
  env: Env;
  series: { desired?: Point[]; inService?: Point[]; cpu?: Point[]; networkIn?: Point[] };
  activities: { t: string; status: string; description: string; cause: string }[];
}

export interface CostEnv {
  ec2: number;
  ebs: number;
  ipv4: number;
  alb: number;
  hourly: number;
}

export interface Cost {
  estimate: { hourly: number; daily: number; monthly: number; byEnv: Record<string, CostEnv> };
  freeTier: { used: number; limit: number; percent: number; forecast: number; forecastPercent: number; level: "ok" | "warning" | "danger" } | { error: string } | null;
  costExplorer: string;
}

export interface SnapshotIndex {
  dir: string;
  kind: "sample" | "recorded";
  recordedAt: string;
  note?: string;
}
