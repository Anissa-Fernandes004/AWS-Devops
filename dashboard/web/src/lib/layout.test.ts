import { describe, expect, it } from "vitest";
import { layoutTopology } from "./layout";
import type { Topology } from "./types";

const topo: Topology = {
  env: "prod",
  state: "running",
  nodes: [
    { id: "vpc", type: "vpc", label: "vpc", data: {} },
    { id: "az-a", type: "az", label: "a", parent: "vpc", data: {} },
    { id: "az-b", type: "az", label: "b", parent: "vpc", data: {} },
    { id: "sn-a", type: "subnet", label: "a", parent: "az-a", data: {} },
    { id: "sn-b", type: "subnet", label: "b", parent: "az-b", data: {} },
    { id: "i-1", type: "instance", label: "i-1", parent: "sn-a", data: {} },
    { id: "i-2", type: "instance", label: "i-2", parent: "sn-a", data: {} },
    { id: "igw", type: "igw", label: "igw", data: {} },
    { id: "asg", type: "asg", label: "asg", data: {} },
  ],
  edges: [],
};

describe("layoutTopology", () => {
  const boxes = layoutTopology(topo);
  const get = (id: string) => boxes.find((b) => b.id === id)!;

  it("places every node once", () => {
    expect(boxes).toHaveLength(topo.nodes.length);
  });

  it("lists parents before children", () => {
    for (const b of boxes) if (b.parentId) expect(boxes.findIndex((p) => p.id === b.parentId)).toBeLessThan(boxes.indexOf(b));
  });

  it("stacks instances inside the subnet and grows it", () => {
    expect(get("i-2").y).toBeGreaterThan(get("i-1").y);
    expect(get("sn-a").h).toBeGreaterThan(get("i-2").y + get("i-2").h);
    expect(get("az-b").x).toBeGreaterThan(get("az-a").x + get("az-a").w - 1);
  });

  it("puts the ASG below the VPC", () => {
    expect(get("asg").y).toBeGreaterThan(get("vpc").y + get("vpc").h);
  });
});
