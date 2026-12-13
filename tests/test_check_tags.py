import json

import check_tags

GOOD = {"Environment": "dev", "Owner": "me", "Project": "uc14"}


def change(after, mode="managed"):
    return {"address": "aws_instance.x", "mode": mode, "change": {"after": after}}


def test_complete_tags_pass():
    assert check_tags.find_problems({"resource_changes": [change({"tags_all": GOOD})]}) == []


def test_missing_and_empty_tags_fail():
    tags = {"Environment": "dev", "Owner": ""}
    problems = check_tags.find_problems({"resource_changes": [change({"tags_all": tags})]})
    assert problems == ["aws_instance.x: missing Owner, Project"]


def test_unknown_environment_fails():
    tags = {**GOOD, "Environment": "Dev"}
    assert (
        "unknown Environment 'Dev'"
        in check_tags.find_problems({"resource_changes": [change({"tags_all": tags})]})[0]
    )


def test_deleted_untaggable_and_data_resources_are_ignored():
    changes = [change(None), change({"name": "x"}), change({"tags_all": {}}, mode="data")]
    assert check_tags.find_problems({"resource_changes": changes}) == []


def test_exit_code(tmp_path):
    plan = tmp_path / "plan.json"
    plan.write_text(json.dumps({"resource_changes": [change({"tags_all": None})]}))
    assert check_tags.main(plan) == 1
