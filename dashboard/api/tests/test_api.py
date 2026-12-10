import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from opsdeck_api import app, cost, ingest, topology  # noqa: E402


def test_health_route():
    res = app.handler({"rawPath": "/api/health", "requestContext": {"http": {"method": "GET"}}})
    assert res["statusCode"] == 200
    assert json.loads(res["body"])["ok"] is True


def test_rejects_writes_and_unknown_routes():
    assert app.handler({"rawPath": "/api/health", "requestContext": {"http": {"method": "POST"}}})["statusCode"] == 405
    assert app.handler({"rawPath": "/api/nope", "requestContext": {"http": {"method": "GET"}}})["statusCode"] == 404


def test_invalid_env_is_400():
    res = app.handler({"rawPath": "/api/topology", "queryStringParameters": {"env": "qa"}, "requestContext": {"http": {"method": "GET"}}})
    assert res["statusCode"] == 400
    assert json.loads(res["body"])["error"]["code"] == "InvalidEnv"


def test_run_rate_single_prod_instance():
    est = cost.estimate_run_rate({"prod": {"instances": {"t3.micro": 1}, "ebs_gb": 8, "public_ipv4": 1}})
    # t3.micro ~$8.18 + IPv4 $3.65 + 8 GB gp3 ~$0.73
    assert 12.0 < est["monthly"] < 13.0
    assert est["byEnv"]["prod"]["ipv4"] == 3.65


def test_free_tier_forecast_levels():
    assert cost.free_tier_hours_status(240, 10, 30)["level"] == "ok"
    assert cost.free_tier_hours_status(700, 28, 30)["level"] == "warning"
    s = cost.free_tier_hours_status(760, 30, 30)
    assert s["level"] == "danger" and s["percent"] > 100


def test_topology_containment_and_edges():
    graph = topology.build_topology(
        env="prod",
        vpcs=[{"VpcId": "vpc-1", "CidrBlock": "10.30.0.0/16", "Tags": [{"Key": "Name", "Value": "opsdeck-prod"}]}],
        subnets=[{"SubnetId": "subnet-a", "VpcId": "vpc-1", "AvailabilityZone": "ap-south-1a", "CidrBlock": "10.30.0.0/24", "MapPublicIpOnLaunch": True}],
        instances=[
            {
                "InstanceId": "i-1",
                "SubnetId": "subnet-a",
                "State": {"Name": "running"},
                "InstanceType": "t3.micro",
                "SecurityGroups": [{"GroupId": "sg-1"}],
            }
        ],
        igws=[{"InternetGatewayId": "igw-1", "Attachments": [{"VpcId": "vpc-1"}]}],
        security_groups=[{"GroupId": "sg-1", "GroupName": "web", "IpPermissions": [{"FromPort": 80, "ToPort": 80, "IpRanges": [{"CidrIp": "0.0.0.0/0"}]}]}],
        asgs=[{"AutoScalingGroupName": "opsdeck-prod", "MinSize": 1, "DesiredCapacity": 1, "MaxSize": 3, "Instances": [{"InstanceId": "i-1"}]}],
    )
    by_id = {n["id"]: n for n in graph["nodes"]}
    assert by_id["i-1"]["parent"] == "subnet-a"
    assert by_id["subnet-a"]["parent"] == "vpc-1:ap-south-1a"
    assert by_id["sg-1"]["data"]["rules"] == ["80 from 0.0.0.0/0"]
    targets = {(e["source"], e["target"]) for e in graph["edges"]}
    assert ("asg:opsdeck-prod", "i-1") in targets and ("igw-1", "vpc-1") in targets


def test_ingest_maps_env_from_group():
    item = ingest.to_item({"time": "2026-12-09T10:00:00Z", "detail": {"deploymentGroup": "opsdeck-staging", "deploymentId": "d-1", "state": "SUCCESS"}})
    assert item["env"] == {"S": "staging"} and item["state"] == {"S": "SUCCESS"}


def test_deployments_from_events_folds_start_and_end():
    def ev(ts, did, state, app="ssm"):
        return {"env": {"S": "prod"}, "ts": {"S": ts}, "deployment_id": {"S": did}, "state": {"S": state},
                "application": {"S": app}, "key": {"S": "builds/abc1234.zip"}, "creator": {"S": "anissa"}}

    items = [
        ev("2026-12-10T08:05:00Z", "cmd-2", "Failed"),
        ev("2026-12-10T08:04:00Z", "cmd-2", "InProgress"),
        ev("2026-12-10T08:01:00Z", "cmd-1", "Succeeded"),
        ev("2026-12-10T08:00:00Z", "cmd-1", "InProgress"),
        ev("2026-12-09T10:00:00Z", "d-XYZ", "SUCCESS", app="opsdeck-prod"),
    ]
    out = app.deployments_from_events(items)
    assert [d["id"] for d in out] == ["cmd-2", "cmd-1", "d-XYZ"]
    assert out[0]["status"] == "Failed" and out[0]["error"]
    assert out[1] == {
        "id": "cmd-1", "status": "Succeeded", "createdAt": "2026-12-10T08:00:00Z",
        "completedAt": "2026-12-10T08:01:00Z", "creator": "anissa", "key": "builds/abc1234.zip",
        "rollbackOf": None, "error": None,
    }
    assert out[2]["status"] == "Succeeded"
