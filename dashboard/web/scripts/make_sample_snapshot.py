"""Generate the SAMPLE snapshot shown before any real demo has been recorded.

The data is illustrative (fake IDs, synthetic metrics) and the UI labels it
"Sample data". Replace it with a real recording via `npm run snapshot`.
Run: python scripts/make_sample_snapshot.py
"""

import json
import math
import random
from datetime import datetime, timedelta, timezone
from pathlib import Path

random.seed(7)
OUT = Path(__file__).resolve().parents[1] / "public" / "snapshots" / "sample"
OUT.mkdir(parents=True, exist_ok=True)
NOW = datetime(2026, 12, 9, 14, 30, tzinfo=timezone.utc)


def iso(d: datetime) -> str:
    return d.isoformat().replace("+00:00", "Z")


def write(name: str, data: object) -> None:
    (OUT / f"{name}.json").write_text(json.dumps(data, indent=1) + "\n", encoding="utf-8", newline="\n")


def topology(env: str, cidr2: int, n_instances: int) -> dict:
    vpc = f"vpc-0{env[:3]}example"
    nodes = [{"id": vpc, "type": "vpc", "label": f"opsdeck-{env}", "data": {"cidr": f"10.{cidr2}.0.0/16"}}]
    edges = []
    nodes.append({"id": "igw-0example", "type": "igw", "label": "Internet gateway", "data": {}})
    edges.append({"id": "igw->vpc", "source": "igw-0example", "target": vpc, "label": "0.0.0.0/0"})
    subnets = []
    for i, az in enumerate(["ap-south-1a", "ap-south-1b"]):
        az_id = f"{vpc}:{az}"
        sn = f"subnet-0{env[:3]}{i}example"
        subnets.append(sn)
        nodes.append({"id": az_id, "type": "az", "label": az, "parent": vpc, "data": {}})
        nodes.append({"id": sn, "type": "subnet", "label": f"opsdeck-{env}-public-{az}", "parent": az_id,
                      "data": {"cidr": f"10.{cidr2}.{i}.0/24", "public": True}})
    asg = f"asg:opsdeck-{env}"
    nodes.append({"id": asg, "type": "asg", "label": f"opsdeck-{env}",
                  "data": {"min": 1, "desired": n_instances, "max": 3 if env == "prod" else 2}})
    sg = f"sg-0{env[:3]}example"
    nodes.append({"id": sg, "type": "sg", "label": f"opsdeck-{env}-web",
                  "data": {"rules": ["80 from 0.0.0.0/0", "9100 from admin /32", "9113 from admin /32"]}})
    for k in range(n_instances):
        iid = f"i-0{env[:3]}{k}sample{k}"
        nodes.append({"id": iid, "type": "instance", "label": f"opsdeck-{env}", "parent": subnets[k % 2],
                      "data": {"state": "running", "status": "healthy", "instanceType": "t3.micro",
                               "publicIp": f"203.0.113.{20 + k + cidr2}", "privateIp": f"10.{cidr2}.{k % 2}.{10 + k}",
                               "launchTime": iso(NOW - timedelta(hours=5 - k))}})
        edges.append({"id": f"{asg}->{iid}", "source": asg, "target": iid, "label": "member"})
        edges.append({"id": f"{sg}->{iid}", "source": sg, "target": iid, "label": "protects"})
    return {"env": env, "nodes": nodes, "edges": edges, "state": "running"}


write("topology-prod", topology("prod", 30, 1))
write("topology-staging", topology("staging", 20, 1))
write("topology-dev", {"env": "dev", "nodes": [], "edges": [], "state": "destroyed"})

shas = ["9f8e7d6", "a1b2c3d", "5c4d3e2", "77aa01b", "e0d1c2b", "3b9f2a1"]
releases = []
for i, sha in enumerate(shas):
    created = NOW - timedelta(hours=6 * i + 1)
    r = {"sha": sha, "s3_key": f"builds/{sha}.zip", "s3_version_id": f"v{i}sample", "run_id": str(12000 - i),
         "created_at": iso(created), "status": "built"}
    if i >= 1:
        r["deployed_staging"] = f"d-STG{i}SAMPLE:success"
    if i >= 1 and sha != "77aa01b":
        r["deployed_prod"] = f"d-PRD{i}SAMPLE:success"
    if sha == "77aa01b":
        r["deployed_staging"] = "d-STG3SAMPLE:failure"
    if i == 0:
        r["deployed_staging"] = "d-STG0SAMPLE:success"
    releases.append(r)
write("releases", {"releases": releases})


def deployments(env: str) -> dict:
    out = []
    t = NOW - timedelta(minutes=20)
    for i, sha in enumerate(shas[:5]):
        status = "Succeeded"
        err = None
        rollback = None
        if env == "staging" and sha == "77aa01b":
            status, err = "Failed", "ValidateService: /healthz sha '5c4d3e2' != bundle sha '77aa01b'"
        if env == "prod" and i == 0:
            continue
        created = t - timedelta(hours=6 * i)
        out.append({"id": f"d-{env[:3].upper()}{i}SAMPLE", "status": status, "createdAt": iso(created),
                    "completedAt": iso(created + timedelta(minutes=3, seconds=10 * i)), "creator": "user",
                    "key": f"builds/{sha}.zip", "version": f"v{i}sample", "rollbackOf": rollback, "error": err,
                    "overview": {"Succeeded": 1 if status == "Succeeded" else 0, "Failed": 0 if status == "Succeeded" else 1}})
        if status == "Failed":
            out.append({"id": f"d-{env[:3].upper()}{i}RBSAMPLE", "status": "Succeeded",
                        "createdAt": iso(created + timedelta(minutes=4)), "completedAt": iso(created + timedelta(minutes=7)),
                        "creator": "autoRollback", "key": f"builds/{shas[i + 1]}.zip", "version": "sample",
                        "rollbackOf": f"d-{env[:3].upper()}{i}SAMPLE", "error": None, "overview": {"Succeeded": 1}})
    out.sort(key=lambda d: d["createdAt"], reverse=True)
    return {"env": env, "deployments": out}


write("deployments-prod", deployments("prod"))
write("deployments-staging", deployments("staging"))
write("deployments-dev", {"env": "dev", "deployments": []})

# Scaling: a 3-hour window with a load test burst 1 -> 3 -> 1 in the middle.
series = {"desired": [], "inService": [], "cpu": [], "networkIn": []}
activities = []
start = NOW - timedelta(hours=3)
for m in range(0, 180):
    ts = iso(start + timedelta(minutes=m))
    burst = 60 <= m < 110
    load = math.exp(-((m - 80) / 18) ** 2)
    desired = 1 + (1 if m >= 66 else 0) + (1 if m >= 74 else 0) - (1 if m >= 118 else 0) - (1 if m >= 128 else 0)
    in_service = max(1, desired - (1 if m in (66, 67, 74, 75) else 0))
    series["desired"].append({"t": ts, "v": desired})
    series["inService"].append({"t": ts, "v": in_service})
    if m % 5 == 0:
        cpu = 6 + random.random() * 3 + (load * 70 / max(in_service, 1) * 1.6 if burst or load > 0.05 else 0)
        series["cpu"].append({"t": ts, "v": round(min(cpu, 97), 1)})
        series["networkIn"].append({"t": ts, "v": round(150_000 + load * 9_000_000 / max(in_service, 1) + random.random() * 40_000)})
for m, text, cause in [
    (66, "Launching a new EC2 instance: i-0pro1sample1", "target tracking: CPU above 50% (policy opsdeck-prod-cpu)"),
    (74, "Launching a new EC2 instance: i-0pro2sample2", "target tracking: NetworkIn above target (policy opsdeck-prod-network-in)"),
    (118, "Terminating EC2 instance: i-0pro2sample2", "target tracking: scale in, CPU below target"),
    (128, "Terminating EC2 instance: i-0pro1sample1", "target tracking: scale in, CPU below target"),
]:
    activities.append({"t": iso(start + timedelta(minutes=m)), "status": "Successful", "description": text, "cause": cause})
activities.reverse()
write("scaling-prod", {"env": "prod", "series": series, "activities": activities})

write("cost", {
    "estimate": {"hourly": 0.0331, "daily": 0.79, "monthly": 24.16,
                 "byEnv": {"prod": {"ec2": 8.18, "ebs": 0.73, "ipv4": 3.65, "alb": 0.0, "hourly": 0.0172},
                           "staging": {"ec2": 8.18, "ebs": 0.73, "ipv4": 3.65, "alb": 0.0, "hourly": 0.0172}}},
    "freeTier": {"used": 214.5, "limit": 750, "percent": 28.6, "forecast": 739.0, "forecastPercent": 98.5, "level": "ok"},
    "costExplorer": "disabled ($0.01 per call)",
})

(OUT.parent / "index.json").write_text(json.dumps({
    "dir": "sample", "kind": "sample", "recordedAt": iso(NOW),
    "note": "Illustrative sample data. Replace with a real recording via npm run snapshot.",
}, indent=1) + "\n", encoding="utf-8", newline="\n")
print("wrote", sorted(p.name for p in OUT.iterdir()))
