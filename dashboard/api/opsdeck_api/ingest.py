"""EventBridge -> DynamoDB: record CodeDeploy deployment state changes.

AWS service events on the default bus are free; the table is provisioned at
1 RCU / 1 WCU (within the always-free 25).
"""

from __future__ import annotations

import os
from typing import Any

EVENTS_TABLE = os.environ.get("EVENTS_TABLE", "opsdeck-deploy-events")


def to_item(event: dict[str, Any]) -> dict[str, Any]:
    """Map a 'CodeDeploy Deployment State-change Notification' event to a DynamoDB item."""
    detail = event.get("detail", {})
    group = detail.get("deploymentGroup", "")
    env = group.rsplit("-", 1)[-1] if group.startswith("opsdeck-") else "unknown"
    return {
        "env": {"S": env},
        "ts": {"S": event.get("time", "")},
        "deployment_id": {"S": detail.get("deploymentId", "")},
        "state": {"S": detail.get("state", "")},
        "application": {"S": detail.get("application", "")},
        "group": {"S": group},
    }


def handler(event: dict[str, Any], _context: Any = None) -> dict[str, str]:  # pragma: no cover - AWS call
    import boto3

    boto3.client("dynamodb").put_item(TableName=EVENTS_TABLE, Item=to_item(event))
    return {"status": "ok"}
