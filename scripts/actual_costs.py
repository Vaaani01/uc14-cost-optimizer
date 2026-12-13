"""Build docs/actual-costs.md from real AWS data. Needs AWS access.

Cost Explorer charges $0.01 per request; this script normally makes one.
"""

from datetime import UTC, datetime, timedelta
from pathlib import Path

import boto3

ROOT = Path(__file__).resolve().parent.parent


def cost_by_environment(ce, start, end):
    """Usage cost per Environment tag, before credits and refunds."""
    totals, token = {}, None
    while True:
        page = ce.get_cost_and_usage(
            TimePeriod={"Start": start, "End": end},
            Granularity="DAILY",
            Metrics=["UnblendedCost"],
            GroupBy=[{"Type": "TAG", "Key": "Environment"}],
            Filter={"Not": {"Dimensions": {"Key": "RECORD_TYPE", "Values": ["Credit", "Refund"]}}},
            **({"NextPageToken": token} if token else {}),
        )
        for day in page["ResultsByTime"]:
            for group in day["Groups"]:
                name = group["Keys"][0].split("$", 1)[-1] or "(untagged)"
                amount = float(group["Metrics"]["UnblendedCost"]["Amount"])
                totals[name] = totals.get(name, 0) + amount
        token = page.get("NextPageToken")
        if not token:
            return totals


def peak_cpu(cloudwatch, instance_id, start, end):
    points = cloudwatch.get_metric_statistics(
        Namespace="AWS/EC2",
        MetricName="CPUUtilization",
        Dimensions=[{"Name": "InstanceId", "Value": instance_id}],
        StartTime=start,
        EndTime=end,
        Period=3600,
        Statistics=["Maximum"],
    )["Datapoints"]
    return (max(point["Maximum"] for point in points), len(points)) if points else (None, 0)


def project_instances(ec2):
    pages = ec2.get_paginator("describe_instances").paginate(
        Filters=[{"Name": "tag:Project", "Values": ["uc14"]}]
    )
    for page in pages:
        for reservation in page["Reservations"]:
            for instance in reservation["Instances"]:
                tags = {tag["Key"]: tag["Value"] for tag in instance.get("Tags", [])}
                if instance["State"]["Name"] != "terminated":
                    yield instance["InstanceId"], tags.get("Name", "-"), instance["InstanceType"]


def build(costs, cpu_rows, start, end):
    lines = [
        "# Actual costs",
        "",
        f"Real data from Cost Explorer, {start} to {end} (end date not included).",
        "Before credits and refunds. The newest day or two may still change.",
        "",
        "| Environment tag | Cost (USD) |",
        "|---|---:|",
    ]
    lines += [f"| {name} | ${amount:.4f} |" for name, amount in sorted(costs.items())]
    if not costs:
        lines.append("| No data yet | - |")
    lines += [
        "",
        "## Measured CPU",
        "",
        "| Instance | Size | Peak CPU | Hours of data |",
        "|---|---|---:|---:|",
    ]
    for name, size, cpu, hours in cpu_rows:
        lines.append(
            f"| {name} | {size} | {'no data' if cpu is None else f'{cpu:.1f}%'} | {hours} |"
        )
    return "\n".join([*lines, ""])


def main(days=14):
    now = datetime.now(UTC)
    start = now - timedelta(days=days)
    start_day, end_day = start.date().isoformat(), now.date().isoformat()
    costs = cost_by_environment(boto3.client("ce", region_name="us-east-1"), start_day, end_day)
    cloudwatch = boto3.client("cloudwatch")
    cpu_rows = [
        (name, size, *peak_cpu(cloudwatch, instance_id, start, now))
        for instance_id, name, size in project_instances(boto3.client("ec2"))
    ]
    report = build(costs, cpu_rows, start_day, end_day)
    (ROOT / "docs" / "actual-costs.md").write_text(report, encoding="utf-8")
    print("Wrote docs/actual-costs.md")


if __name__ == "__main__":
    main()
