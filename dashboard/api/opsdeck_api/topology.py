"""Build the infrastructure graph (nodes + edges) from EC2/ASG describe output.

Pure functions: no AWS calls here, so they are unit-testable with fixtures.
"""

from __future__ import annotations

from typing import Any


def _tag(resource: dict[str, Any], key: str, default: str = "") -> str:
    for t in resource.get("Tags", []) or []:
        if t.get("Key") == key:
            return str(t.get("Value", default))
    return default


def build_topology(
    *,
    env: str,
    vpcs: list[dict[str, Any]],
    subnets: list[dict[str, Any]],
    instances: list[dict[str, Any]],
    igws: list[dict[str, Any]],
    security_groups: list[dict[str, Any]],
    asgs: list[dict[str, Any]],
    health: dict[str, str] | None = None,
) -> dict[str, Any]:
    """Return {"env", "nodes", "edges"} for React Flow.

    Containment is expressed with ``parent`` (VPC > AZ > subnet > instance);
    relationships (IGW route, ASG membership, SG rules) are edges.
    """
    health = health or {}
    nodes: list[dict[str, Any]] = []
    edges: list[dict[str, Any]] = []

    for vpc in vpcs:
        vid = vpc["VpcId"]
        nodes.append({"id": vid, "type": "vpc", "label": _tag(vpc, "Name", vid), "data": {"cidr": vpc.get("CidrBlock")}})

    azs_seen: set[str] = set()
    for sn in subnets:
        az = sn["AvailabilityZone"]
        az_id = f"{sn['VpcId']}:{az}"
        if az_id not in azs_seen:
            azs_seen.add(az_id)
            nodes.append({"id": az_id, "type": "az", "label": az, "parent": sn["VpcId"], "data": {}})
        nodes.append(
            {
                "id": sn["SubnetId"],
                "type": "subnet",
                "label": _tag(sn, "Name", sn["SubnetId"]),
                "parent": az_id,
                "data": {"cidr": sn.get("CidrBlock"), "public": bool(sn.get("MapPublicIpOnLaunch"))},
            }
        )

    for igw in igws:
        gid = igw["InternetGatewayId"]
        nodes.append({"id": gid, "type": "igw", "label": "Internet gateway", "data": {}})
        for att in igw.get("Attachments", []):
            edges.append({"id": f"{gid}->{att['VpcId']}", "source": gid, "target": att["VpcId"], "label": "0.0.0.0/0"})

    asg_of: dict[str, str] = {}
    for asg in asgs:
        name = asg["AutoScalingGroupName"]
        nodes.append(
            {
                "id": f"asg:{name}",
                "type": "asg",
                "label": name,
                "data": {
                    "min": asg.get("MinSize"),
                    "desired": asg.get("DesiredCapacity"),
                    "max": asg.get("MaxSize"),
                },
            }
        )
        for inst in asg.get("Instances", []):
            asg_of[inst["InstanceId"]] = name

    for inst in instances:
        iid = inst["InstanceId"]
        state = inst.get("State", {}).get("Name", "unknown")
        status = health.get(iid) or ("healthy" if state == "running" else state)
        nodes.append(
            {
                "id": iid,
                "type": "instance",
                "label": _tag(inst, "Name", iid),
                "parent": inst.get("SubnetId"),
                "data": {
                    "state": state,
                    "status": status,
                    "instanceType": inst.get("InstanceType"),
                    "publicIp": inst.get("PublicIpAddress"),
                    "privateIp": inst.get("PrivateIpAddress"),
                    "launchTime": str(inst.get("LaunchTime", "")),
                },
            }
        )
        if iid in asg_of:
            edges.append({"id": f"asg:{asg_of[iid]}->{iid}", "source": f"asg:{asg_of[iid]}", "target": iid, "label": "member"})
        for sg in inst.get("SecurityGroups", []):
            edges.append({"id": f"{sg['GroupId']}->{iid}", "source": sg["GroupId"], "target": iid, "label": "protects"})

    for sg in security_groups:
        rules = []
        for perm in sg.get("IpPermissions", []):
            ports = f"{perm.get('FromPort', 'all')}" if perm.get("FromPort") == perm.get("ToPort") else f"{perm.get('FromPort')}-{perm.get('ToPort')}"
            for rng in perm.get("IpRanges", []):
                rules.append(f"{ports} from {rng.get('CidrIp')}")
        nodes.append({"id": sg["GroupId"], "type": "sg", "label": sg.get("GroupName", sg["GroupId"]), "data": {"rules": rules}})

    return {"env": env, "nodes": nodes, "edges": edges}
