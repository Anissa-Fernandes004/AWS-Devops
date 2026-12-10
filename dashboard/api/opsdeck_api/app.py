"""Lambda function URL handler for the OpsDeck read-only API.

Routes (GET only):
  /api/health
  /api/topology?env=prod
  /api/deployments?env=prod
  /api/releases
  /api/scaling?env=prod
  /api/cost

Write actions (deploy, rollback, spin up/down) are NOT exposed here. The UI
deep-links to GitHub Actions workflow_dispatch pages, which are protected by
GitHub Environments with required reviewers. That keeps this API read-only and
free of operator credentials.
"""

from __future__ import annotations

import datetime as dt
import json
import os
import time
from typing import Any, Callable

from . import cost as cost_mod
from . import topology as topo_mod

ENVS = ("dev", "staging", "prod")
PROJECT = os.environ.get("PROJECT_TAG", "opsdeck")
RELEASES_TABLE = os.environ.get("RELEASES_TABLE", "opsdeck-releases")
EVENTS_TABLE = os.environ.get("EVENTS_TABLE", "opsdeck-deploy-events")
CACHE_TTL = int(os.environ.get("CACHE_TTL_SECONDS", "60"))

_cache: dict[str, tuple[float, Any]] = {}


class HttpError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _client(name: str, region: str | None = None):  # pragma: no cover - thin boto3 wrapper
    import boto3

    return boto3.client(name, region_name=region) if region else boto3.client(name)


def _cached(key: str, fn: Callable[[], Any], ttl: int = CACHE_TTL) -> Any:
    now = time.time()
    hit = _cache.get(key)
    if hit and now - hit[0] < ttl:
        return hit[1]
    value = fn()
    _cache[key] = (now, value)
    return value


def _env_param(query: dict[str, str]) -> str:
    env = query.get("env", "prod")
    if env not in ENVS:
        raise HttpError(400, "InvalidEnv", f"env must be one of {', '.join(ENVS)}")
    return env


def _env_filter(env: str) -> list[dict[str, Any]]:
    return [{"Name": "tag:Project", "Values": [PROJECT]}, {"Name": "tag:Environment", "Values": [env]}]


# ------------------------- handlers -------------------------


def get_topology(query: dict[str, str]) -> dict[str, Any]:  # pragma: no cover - AWS calls
    env = _env_param(query)

    def load() -> dict[str, Any]:
        ec2 = _client("ec2")
        asg = _client("autoscaling")
        flt = _env_filter(env)
        vpcs = ec2.describe_vpcs(Filters=flt)["Vpcs"]
        vpc_ids = [v["VpcId"] for v in vpcs]
        if not vpc_ids:
            return {"env": env, "nodes": [], "edges": [], "state": "destroyed"}
        by_vpc = [{"Name": "vpc-id", "Values": vpc_ids}]
        subnets = ec2.describe_subnets(Filters=by_vpc)["Subnets"]
        igws = ec2.describe_internet_gateways(Filters=[{"Name": "attachment.vpc-id", "Values": vpc_ids}])["InternetGateways"]
        sgs = [g for g in ec2.describe_security_groups(Filters=by_vpc)["SecurityGroups"] if g["GroupName"] != "default"]
        reservations = ec2.describe_instances(
            Filters=flt + [{"Name": "instance-state-name", "Values": ["pending", "running", "stopping", "stopped"]}]
        )["Reservations"]
        instances = [i for r in reservations for i in r["Instances"]]
        groups = asg.describe_auto_scaling_groups(Filters=[{"Name": "tag:Environment", "Values": [env]}, {"Name": "tag:Project", "Values": [PROJECT]}])[
            "AutoScalingGroups"
        ]
        graph = topo_mod.build_topology(
            env=env, vpcs=vpcs, subnets=subnets, instances=instances, igws=igws, security_groups=sgs, asgs=groups
        )
        graph["state"] = "running" if instances else "empty"
        return graph

    return _cached(f"topology:{env}", load)


_STATE_MAP = {
    # CodeDeploy EventBridge states (written by ingest.py)
    "START": "InProgress",
    "SUCCESS": "Succeeded",
    "FAILURE": "Failed",
    "STOP": "Stopped",
    "READY": "Ready",
}


def deployments_from_events(items: list[dict[str, Any]], limit: int = 20) -> list[dict[str, Any]]:
    """Fold deploy_events rows (newest first) into one record per deployment id.

    Rows come from two writers with the same schema: the ingest Lambda (CodeDeploy
    events) and .github/workflows/_deploy.yml (SSM deploys).
    """

    def s(item: dict[str, Any], key: str) -> str | None:
        return item.get(key, {}).get("S")

    by_id: dict[str, dict[str, Any]] = {}
    for item in sorted(items, key=lambda i: s(i, "ts") or ""):
        did = s(item, "deployment_id")
        if not did:
            continue
        state = s(item, "state") or ""
        status = _STATE_MAP.get(state, state)
        ts = s(item, "ts")
        rec = by_id.setdefault(
            did,
            {
                "id": did,
                "status": status,
                "createdAt": ts,
                "completedAt": None,
                "creator": s(item, "creator"),
                "key": s(item, "key"),
                "rollbackOf": None,
                "error": None,
            },
        )
        rec["status"] = status
        if status in ("Succeeded", "Failed", "Stopped"):
            rec["completedAt"] = ts
            if status == "Failed":
                rec["error"] = "Failed validation; see the workflow log" if s(item, "application") == "ssm" else None
    return sorted(by_id.values(), key=lambda d: d["createdAt"] or "", reverse=True)[:limit]


def get_deployments(query: dict[str, str]) -> dict[str, Any]:  # pragma: no cover - AWS calls
    env = _env_param(query)

    def load() -> dict[str, Any]:
        res = _client("dynamodb").query(
            TableName=EVENTS_TABLE,
            KeyConditionExpression="#e = :e",
            ExpressionAttributeNames={"#e": "env"},
            ExpressionAttributeValues={":e": {"S": env}},
            ScanIndexForward=False,
            Limit=100,
        )
        return {"env": env, "deployments": deployments_from_events(res.get("Items", []))}

    return _cached(f"deployments:{env}", load, ttl=10)


def get_releases(_query: dict[str, str]) -> dict[str, Any]:  # pragma: no cover - AWS calls
    def load() -> dict[str, Any]:
        ddb = _client("dynamodb")
        items = ddb.scan(TableName=RELEASES_TABLE, Limit=50)["Items"]
        releases = [{k: list(v.values())[0] for k, v in it.items()} for it in items]
        releases.sort(key=lambda r: r.get("created_at", ""), reverse=True)
        return {"releases": releases[:20]}

    return _cached("releases", load, ttl=15)


def get_scaling(query: dict[str, str]) -> dict[str, Any]:  # pragma: no cover - AWS calls
    env = _env_param(query)

    def load() -> dict[str, Any]:
        cw = _client("cloudwatch")
        asg_name = f"{PROJECT}-{env}"
        end = dt.datetime.now(dt.timezone.utc)
        start = end - dt.timedelta(hours=3)
        dims = [{"Name": "AutoScalingGroupName", "Value": asg_name}]
        queries = [
            ("desired", "AWS/AutoScaling", "GroupDesiredCapacity", "Average", 60),
            ("inService", "AWS/AutoScaling", "GroupInServiceInstances", "Average", 60),
            ("cpu", "AWS/EC2", "CPUUtilization", "Average", 300),
            ("networkIn", "AWS/EC2", "NetworkIn", "Average", 300),
        ]
        res = cw.get_metric_data(
            MetricDataQueries=[
                {"Id": qid, "MetricStat": {"Metric": {"Namespace": ns, "MetricName": m, "Dimensions": dims}, "Period": per, "Stat": st}}
                for qid, ns, m, st, per in queries
            ],
            StartTime=start,
            EndTime=end,
        )
        series = {
            r["Id"]: [{"t": t.isoformat(), "v": v} for t, v in sorted(zip(r["Timestamps"], r["Values"]))] for r in res["MetricDataResults"]
        }
        try:
            acts = _client("autoscaling").describe_scaling_activities(AutoScalingGroupName=asg_name, MaxRecords=20).get("Activities", [])
        except Exception as exc:  # a destroyed dev/staging environment has no ASG
            if getattr(exc, "response", {}).get("Error", {}).get("Code") != "ValidationError":
                raise
            acts = []
        activities = [{"t": a["StartTime"].isoformat(), "status": a["StatusCode"], "description": a["Description"], "cause": a["Cause"]} for a in acts]
        return {"env": env, "series": series, "activities": activities}

    return _cached(f"scaling:{env}", load)


def get_cost(_query: dict[str, str]) -> dict[str, Any]:  # pragma: no cover - AWS calls
    def load() -> dict[str, Any]:
        ec2 = _client("ec2")
        inventory: dict[str, Any] = {}
        reservations = ec2.describe_instances(
            Filters=[{"Name": "tag:Project", "Values": [PROJECT]}, {"Name": "instance-state-name", "Values": ["pending", "running"]}]
        )["Reservations"]
        for inst in (i for r in reservations for i in r["Instances"]):
            env = next((t["Value"] for t in inst.get("Tags", []) if t["Key"] == "Environment"), "unknown")
            e = inventory.setdefault(env, {"instances": {}, "ebs_gb": 0, "public_ipv4": 0, "albs": 0})
            e["instances"][inst["InstanceType"]] = e["instances"].get(inst["InstanceType"], 0) + 1
            e["ebs_gb"] += 8
            e["public_ipv4"] += 1 if inst.get("PublicIpAddress") else 0
        estimate = cost_mod.estimate_run_rate(inventory)

        free_tier: dict[str, Any] | None = None
        try:
            ft = _client("freetier", "us-east-1").get_free_tier_usage(
                filter={"Dimensions": {"Key": "SERVICE", "Values": ["Amazon Elastic Compute Cloud"], "MatchOptions": ["EQUALS"]}}
            )
            hours = sum(u["actualUsageAmount"] for u in ft.get("freeTierUsages", []) if u.get("unit") == "Hrs")
            today = dt.date.today()
            next_month = (today.replace(day=28) + dt.timedelta(days=4)).replace(day=1)
            free_tier = cost_mod.free_tier_hours_status(hours, today.day, (next_month - dt.timedelta(days=1)).day)
        except Exception as exc:  # noqa: BLE001 - surface as data, never fail the page
            free_tier = {"error": type(exc).__name__}

        return {"estimate": estimate, "freeTier": free_tier, "costExplorer": "disabled ($0.01 per call)"}

    return _cached("cost", load, ttl=3600)


ROUTES: dict[str, Callable[[dict[str, str]], Any]] = {
    "/api/health": lambda _q: {"ok": True, "time": dt.datetime.now(dt.timezone.utc).isoformat()},
    "/api/topology": get_topology,
    "/api/deployments": get_deployments,
    "/api/releases": get_releases,
    "/api/scaling": get_scaling,
    "/api/cost": get_cost,
}


def _response(status: int, body: Any) -> dict[str, Any]:
    # CORS is configured on the function URL itself (see Terraform), not here.
    return {
        "statusCode": status,
        "headers": {"content-type": "application/json", "cache-control": "no-store"},
        "body": json.dumps(body, default=str),
    }


def handler(event: dict[str, Any], _context: Any = None) -> dict[str, Any]:
    http = event.get("requestContext", {}).get("http", {})
    method = http.get("method", "GET")
    path = event.get("rawPath") or http.get("path") or "/"
    query = event.get("queryStringParameters") or {}

    if method == "OPTIONS":
        return _response(204, {})
    if method != "GET":
        return _response(405, {"error": {"code": "MethodNotAllowed", "message": "read-only API"}})
    route = ROUTES.get(path.rstrip("/") or "/")
    if route is None:
        return _response(404, {"error": {"code": "NotFound", "message": path}})
    try:
        return _response(200, route(query))
    except HttpError as e:
        return _response(e.status, {"error": {"code": e.code, "message": e.message}})
    except Exception as e:  # noqa: BLE001
        code = getattr(e, "response", {}).get("Error", {}).get("Code", type(e).__name__)
        return _response(502, {"error": {"code": code, "message": "upstream AWS call failed"}})
