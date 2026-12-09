// Deterministic containment layout for the topology graph:
// IGW on the left, VPC > AZ columns > subnet > instances, ASG and SG below.
import type { Topology, TopoNode } from "./types";

export interface Box {
  id: string;
  node: TopoNode;
  x: number;
  y: number;
  w: number;
  h: number;
  parentId?: string;
}

const INST_W = 220;
const INST_H = 60;
const GAP = 12;
const PAD = 16;
const HEAD = 34;

export function layoutTopology(t: Topology): Box[] {
  const boxes: Box[] = [];
  const byType = (type: TopoNode["type"]) => t.nodes.filter((n) => n.type === type);
  const children = (id: string) => t.nodes.filter((n) => n.parent === id);

  const igw = byType("igw")[0];
  let vpcX = 0;
  if (igw) {
    boxes.push({ id: igw.id, node: igw, x: 0, y: 60, w: 160, h: 56 });
    vpcX = 220;
  }

  let vpcBottom = 0;
  let maxRight = vpcX;
  byType("vpc").forEach((vpc, vi) => {
    const azs = children(vpc.id);
    const azBoxes: Box[] = [];
    let azX = PAD;
    let azMaxH = 0;
    for (const az of azs) {
      const subnets = children(az.id);
      let snY = HEAD;
      const snBoxes: Box[] = [];
      for (const sn of subnets) {
        const insts = children(sn.id);
        const h = HEAD + Math.max(1, insts.length) * (INST_H + GAP) + PAD - GAP;
        insts.forEach((inst, i) =>
          boxes.push({ id: inst.id, node: inst, x: PAD, y: HEAD + i * (INST_H + GAP), w: INST_W, h: INST_H, parentId: sn.id }),
        );
        snBoxes.push({ id: sn.id, node: sn, x: PAD, y: snY, w: INST_W + 2 * PAD, h, parentId: az.id });
        snY += h + GAP;
      }
      const azW = INST_W + 4 * PAD;
      const azH = Math.max(snY + PAD - GAP, 120);
      azBoxes.push({ id: az.id, node: az, x: azX, y: HEAD, w: azW, h: azH, parentId: vpc.id }, ...snBoxes);
      azX += azW + PAD;
      azMaxH = Math.max(azMaxH, azH);
    }
    const vpcW = Math.max(azX, 300);
    const vpcH = HEAD + azMaxH + PAD;
    const y = vi * (vpcH + 40);
    boxes.push({ id: vpc.id, node: vpc, x: vpcX, y, w: vpcW, h: vpcH }, ...azBoxes);
    vpcBottom = y + vpcH;
    maxRight = Math.max(maxRight, vpcX + vpcW);
  });

  const below = [...byType("asg"), ...byType("sg")];
  below.forEach((n, i) => boxes.push({ id: n.id, node: n, x: vpcX + i * 260, y: vpcBottom + 60, w: 230, h: 64 }));

  // React Flow requires parents before children.
  const order: Record<string, number> = { vpc: 0, az: 1, subnet: 2, instance: 3, igw: 4, asg: 5, sg: 6 };
  return boxes.sort((a, b) => order[a.node.type] - order[b.node.type]);
}
