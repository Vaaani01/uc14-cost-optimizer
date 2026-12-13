"""Stop or start non-production EC2 and RDS resources, selected by tag.

Event: {"action": "stop" | "start", "dry_run": true | false}

Only resources whose Environment tag is in TARGET_ENVIRONMENTS are touched.
The IAM role enforces the same rule, so a bug here still cannot stop production.
"""

import json
import logging
import os
import time

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

logger = logging.getLogger()
logger.setLevel(logging.INFO)

# Hard block: these are refused even if someone adds them to TARGET_ENVIRONMENTS.
PROTECTED_ENVIRONMENTS = {"prod", "production"}
OPT_OUT_TAG = "AutoSchedule"

# The resource state each action applies to.
EC2_STATE_FOR = {"stop": "running", "start": "stopped"}
RDS_STATE_FOR = {"stop": "available", "start": "stopped"}

AWS_CONFIG = Config(retries={"max_attempts": 5, "mode": "standard"})


class SchedulerError(Exception):
    """At least one resource could not be stopped or started."""


def target_environments():
    raw = os.environ.get("TARGET_ENVIRONMENTS", "dev,test")
    targets = {item.strip() for item in raw.split(",") if item.strip()}
    blocked = {env for env in targets if env.lower() in PROTECTED_ENVIRONMENTS}
    if blocked:
        raise ValueError(f"Refusing to schedule protected environments: {sorted(blocked)}")
    if not targets:
        raise ValueError("TARGET_ENVIRONMENTS is empty")
    return targets


def tags_to_dict(tags):
    return {tag["Key"]: tag["Value"] for tag in tags or []}


def in_scope(tags, targets):
    opted_out = tags.get(OPT_OUT_TAG, "true").lower() == "false"
    return tags.get("Environment") in targets and not opted_out


def find_ec2(ec2, action, targets):
    pages = ec2.get_paginator("describe_instances").paginate(
        Filters=[
            {"Name": "tag:Environment", "Values": sorted(targets)},
            {"Name": "instance-state-name", "Values": [EC2_STATE_FOR[action]]},
        ]
    )
    return [
        instance["InstanceId"]
        for page in pages
        for reservation in page["Reservations"]
        for instance in reservation["Instances"]
        if in_scope(tags_to_dict(instance.get("Tags")), targets)
    ]


def find_rds(rds, action, targets):
    found = []
    for page in rds.get_paginator("describe_db_instances").paginate():
        for db in page["DBInstances"]:
            # Aurora members are stopped through their cluster, and instances
            # with read replicas (or that are replicas) cannot be stopped.
            unsupported = (
                db.get("DBClusterIdentifier")
                or db.get("ReadReplicaSourceDBInstanceIdentifier")
                or db.get("ReadReplicaDBInstanceIdentifiers")
            )
            if unsupported or db["DBInstanceStatus"] != RDS_STATE_FOR[action]:
                continue
            if in_scope(tags_to_dict(db.get("TagList")), targets):
                found.append(db["DBInstanceIdentifier"])
    return found


def apply_action(action, ec2, rds, ec2_ids, rds_ids):
    """Act on resources one at a time so one failure does not block the rest."""
    calls = [
        ("ec2", rid, getattr(ec2, f"{action}_instances"), {"InstanceIds": [rid]}) for rid in ec2_ids
    ] + [
        ("rds", rid, getattr(rds, f"{action}_db_instance"), {"DBInstanceIdentifier": rid})
        for rid in rds_ids
    ]
    succeeded, failed = [], []
    for service, rid, call, kwargs in calls:
        try:
            call(**kwargs)
            succeeded.append(f"{service}:{rid}")
        except (ClientError, BotoCoreError) as error:
            logger.error("Could not %s %s:%s: %s", action, service, rid, error)
            code = (
                error.response["Error"]["Code"]
                if isinstance(error, ClientError)
                else type(error).__name__
            )
            failed.append({"resource": f"{service}:{rid}", "error": code})
    return succeeded, failed


def emit_metrics(action, succeeded, failed):
    """Write metrics in CloudWatch Embedded Metric Format (a plain log line)."""
    names = ["RunCompleted", "ResourcesChanged", "ResourcesFailed"]
    print(
        json.dumps(
            {
                "_aws": {
                    "Timestamp": int(time.time() * 1000),
                    "CloudWatchMetrics": [
                        {
                            "Namespace": os.environ.get("METRIC_NAMESPACE", "UC14/Scheduler"),
                            "Dimensions": [["Action"]],
                            "Metrics": [{"Name": name, "Unit": "Count"} for name in names],
                        }
                    ],
                },
                "Action": action,
                "RunCompleted": 1,
                "ResourcesChanged": len(succeeded),
                "ResourcesFailed": len(failed),
            }
        )
    )


def notify(sns, action, succeeded, failed):
    """Email a summary. A notification problem must not fail the run itself."""
    topic = os.environ.get("SNS_TOPIC_ARN")
    if not topic or not (succeeded or failed):
        return
    lines = [f"Action: {action}", "", f"Succeeded ({len(succeeded)}):"]
    lines += [f"  - {item}" for item in succeeded] or ["  none"]
    lines += ["", f"Failed ({len(failed)}):"]
    lines += [f"  - {item['resource']}: {item['error']}" for item in failed] or ["  none"]
    status = "FAILED" if failed else "OK"
    try:
        sns.publish(
            TopicArn=topic,
            Subject=f"[UC14] Non-prod {action}: {status}",
            Message="\n".join(lines),
        )
    except (ClientError, BotoCoreError) as error:
        logger.error("Could not send the summary: %s", error)


def lambda_handler(event, _context):
    action = event.get("action")
    if action not in EC2_STATE_FOR:
        raise ValueError(f"action must be 'stop' or 'start', got {action!r}")
    dry_run = event.get("dry_run", False)
    if not isinstance(dry_run, bool):
        raise ValueError("dry_run must be true or false")

    targets = target_environments()
    ec2 = boto3.client("ec2", config=AWS_CONFIG)
    rds = boto3.client("rds", config=AWS_CONFIG)
    ec2_ids = find_ec2(ec2, action, targets)
    rds_ids = find_rds(rds, action, targets)

    result = {
        "action": action,
        "dry_run": dry_run,
        "environments": sorted(targets),
        "matched": [f"ec2:{i}" for i in ec2_ids] + [f"rds:{i}" for i in rds_ids],
        "succeeded": [],
        "failed": [],
    }
    if not dry_run:
        succeeded, failed = apply_action(action, ec2, rds, ec2_ids, rds_ids)
        result.update(succeeded=succeeded, failed=failed)
        emit_metrics(action, succeeded, failed)
        notify(boto3.client("sns", config=AWS_CONFIG), action, succeeded, failed)

    logger.info(json.dumps(result))
    if result["failed"]:
        # Fail the invocation so the retry, the alarm and the dead-letter queue work.
        raise SchedulerError(json.dumps(result["failed"]))
    return result
