"""Fail the pipeline if a planned AWS resource is missing a required tag.

Usage: terraform show -json plan.tfplan > plan.json
       python scripts/check_tags.py plan.json
"""

import json
import sys

REQUIRED = ("Environment", "Owner", "Project")
ALLOWED_ENVIRONMENTS = {"dev", "test", "prod", "shared"}


def find_problems(plan):
    problems = []
    for change in plan.get("resource_changes", []):
        planned = change["change"].get("after")
        # Data sources, deletions and resource types without tags are skipped.
        if change["mode"] != "managed" or not planned or "tags_all" not in planned:
            continue
        tags = planned["tags_all"] or {}
        missing = [key for key in REQUIRED if not tags.get(key)]
        if missing:
            problems.append(f"{change['address']}: missing {', '.join(missing)}")
        elif tags["Environment"] not in ALLOWED_ENVIRONMENTS:
            problems.append(f"{change['address']}: unknown Environment '{tags['Environment']}'")
    return problems


def main(path):
    with open(path, encoding="utf-8") as file:
        problems = find_problems(json.load(file))
    for problem in problems:
        print(f"TAG POLICY: {problem}")
    print("Tag policy failed." if problems else "Tag policy passed.")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
