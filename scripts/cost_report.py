"""Build docs/cost-report.md from published AWS prices.

Every figure is an estimate. Real spend comes from scripts/actual_costs.py.
"""

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HOURS_PER_MONTH = 730
ON_HOURS_PER_WEEK = 12 * 5  # 8 am to 8 pm, Monday to Friday
ON_FRACTION = ON_HOURS_PER_WEEK / 168
# Small and medium burstable sizes can sustain 20% CPU without using credits. Each
# smaller size keeps 2 vCPUs but has half the memory, so memory must be checked too.
RIGHT_SIZE_BELOW_CPU = 20
ONE_SIZE_DOWN = {
    "t3.large": "t3.medium",
    "t3.medium": "t3.small",
    "db.t4g.medium": "db.t4g.small",
}


def smaller_size(resource):
    cpu = resource.get("sample_peak_cpu")
    if cpu is None or cpu >= RIGHT_SIZE_BELOW_CPU:
        return None
    return ONE_SIZE_DOWN.get(resource["size"])


def cost_row(resource, prices):
    count, size = resource["count"], resource["size"]
    storage_type = "rds_gp3" if size.startswith("db.") else "ebs_gp3"
    storage = count * resource["storage_gb"] * prices["gb_month"][storage_type]
    always_on = count * prices["hourly"][size] * HOURS_PER_MONTH
    fraction = 1 if resource["environment"] == "prod" else ON_FRACTION
    target = smaller_size(resource) or size
    right_sized = count * prices["hourly"][target] * HOURS_PER_MONTH * fraction
    return {
        **resource,
        "before": always_on + storage,
        "scheduled": always_on * fraction + storage,
        "right_sized": right_sized + storage,
        "target": target,
    }


def summarise(fleet, prices):
    rows = [cost_row(resource, prices) for resource in fleet["resources"]]
    fixed = sum(prices["monthly"][item] for item in fleet["fixed"])
    totals = {
        key: sum(row[key] for row in rows) + fixed for key in ("before", "scheduled", "right_sized")
    }
    return rows, fixed, totals


def percent(before, after):
    return f"{(before - after) / before:.0%}"


def section(fleet, prices):
    rows, fixed, totals = summarise(fleet, prices)
    lines = [
        f"> **{fleet['label']}**",
        "",
        "| Resource | Environment | Size | Count | Always on | With schedule | Saving |",
        "|---|---|---|---:|---:|---:|---:|",
    ]
    for row in rows:
        lines.append(
            f"| {row['name']} | {row['environment']} | {row['size']} | {row['count']} "
            f"| ${row['before']:.2f} | ${row['scheduled']:.2f} "
            f"| ${row['before'] - row['scheduled']:.2f} |"
        )
    if fixed:
        names = " + ".join(fleet["fixed"])
        lines.append(f"| {names} | shared | - | - | ${fixed:.2f} | ${fixed:.2f} | $0.00 |")
    before, after = totals["before"], totals["scheduled"]
    lines.append(
        f"| **Total per month** | | | | **${before:.2f}** | **${after:.2f}** "
        f"| **${before - after:.2f} ({percent(before, after)})** |"
    )
    return lines, rows, totals


def build(prices, project, sample):
    project_lines, _, _ = section(project, prices)
    sample_lines, sample_rows, totals = section(sample, prices)
    lines = [
        "# Cost report",
        "",
        "> **These are estimates, not billing data.** They are calculated from published AWS",
        "> prices because Cost Explorer needs 24 to 48 hours to show spend by tag.",
        "> Run `scripts/actual_costs.py` to get the real figures once they exist.",
        "",
        f"Prices: {prices['source']}, retrieved {prices['retrieved']}, in {prices['currency']}, "
        "before tax, credits and free tier.",
        "",
        "## Method",
        "",
        f"- Schedule: 8 am to 8 pm, Monday to Friday = {ON_HOURS_PER_WEEK} of 168 hours a week.",
        f"- Non-production compute hours fall by {1 - ON_FRACTION:.1%}.",
        f"- Monthly compute = hourly price x {HOURS_PER_MONTH} hours x share of time running.",
        "- Storage is charged even when a server is stopped, so it never falls.",
        "- Production always runs.",
        "- Lambda, EventBridge Scheduler, SNS, SQS and CloudWatch use is tiny and is left out.",
        "",
        "## 1. This project",
        "",
        *project_lines,
        "",
        "## 2. The college scenario",
        "",
        *sample_lines,
        "",
        "### Right-sizing",
        "",
        f"Rule: if peak CPU is below {RIGHT_SIZE_BELOW_CPU}%, go down one size. That is the",
        "CPU level the smaller size can sustain. It keeps 2 vCPUs but has half the memory,",
        "so check memory first (EC2 does not report it by default).",
        "The CPU values are invented samples.",
        "",
        "| Resource | Sample peak CPU | Recommendation | Extra saving per month |",
        "|---|---:|---|---:|",
    ]
    for row in sample_rows:
        advice = "Keep" if row["target"] == row["size"] else f"{row['size']} → {row['target']}"
        lines.append(
            f"| {row['name']} | {row['sample_peak_cpu']}% | {advice} "
            f"| ${row['scheduled'] - row['right_sized']:.2f} |"
        )
    lines += [
        "",
        "### Result",
        "",
        "| Stage | Monthly cost | Total saving |",
        "|---|---:|---:|",
        f"| Always on | ${totals['before']:.2f} | - |",
        f"| With schedule | ${totals['scheduled']:.2f} "
        f"| {percent(totals['before'], totals['scheduled'])} |",
        f"| With schedule and right-sizing | ${totals['right_sized']:.2f} "
        f"| {percent(totals['before'], totals['right_sized'])} |",
        "",
    ]
    return "\n".join(lines)


def load(name):
    return json.loads((ROOT / "data" / name).read_text(encoding="utf-8"))


if __name__ == "__main__":
    report = build(
        load("prices.json"), load("project_fleet.json"), load("sample_college_fleet.json")
    )
    (ROOT / "docs" / "cost-report.md").write_text(report, encoding="utf-8")
    print("Wrote docs/cost-report.md")
