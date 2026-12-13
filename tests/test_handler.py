import json

import boto3
import pytest
from botocore.exceptions import ClientError
from moto import mock_aws

from scheduler import handler

REGION = "ap-south-1"


@pytest.fixture(autouse=True)
def aws_env(monkeypatch):
    # Fake values only: moto intercepts every call, nothing reaches AWS.
    monkeypatch.setenv("AWS_ACCESS_KEY_ID", "testing")
    monkeypatch.setenv("AWS_SECRET_ACCESS_KEY", "testing")
    monkeypatch.setenv("AWS_DEFAULT_REGION", REGION)
    monkeypatch.setenv("TARGET_ENVIRONMENTS", "dev,test")
    monkeypatch.delenv("SNS_TOPIC_ARN", raising=False)
    with mock_aws():
        yield


def make_ec2(environment, **extra_tags):
    ec2 = boto3.client("ec2")
    tags = {"Environment": environment, "Owner": "me", "Project": "uc14", **extra_tags}
    image = ec2.describe_images(Owners=["amazon"])["Images"][0]["ImageId"]
    return ec2.run_instances(
        ImageId=image,
        MinCount=1,
        MaxCount=1,
        InstanceType="t3.micro",
        TagSpecifications=[
            {
                "ResourceType": "instance",
                "Tags": [{"Key": k, "Value": v} for k, v in tags.items()],
            }
        ],
    )["Instances"][0]["InstanceId"]


def make_rds(name, environment, **kwargs):
    boto3.client("rds").create_db_instance(
        DBInstanceIdentifier=name,
        DBInstanceClass="db.t4g.micro",
        Engine="postgres",
        MasterUsername="uc14admin",
        ManageMasterUserPassword=True,
        AllocatedStorage=20,
        Tags=[{"Key": "Environment", "Value": environment}],
        **kwargs,
    )


def ec2_state(instance_id):
    reservations = boto3.client("ec2").describe_instances(InstanceIds=[instance_id])
    return reservations["Reservations"][0]["Instances"][0]["State"]["Name"]


def rds_state(name):
    found = boto3.client("rds").describe_db_instances(DBInstanceIdentifier=name)
    return found["DBInstances"][0]["DBInstanceStatus"]


def test_stop_changes_dev_and_test_but_never_prod():
    dev, test, prod = make_ec2("dev"), make_ec2("test"), make_ec2("prod")
    make_rds("test-db", "test")
    make_rds("prod-db", "prod")

    result = handler.lambda_handler({"action": "stop"}, None)

    assert set(result["succeeded"]) == {f"ec2:{dev}", f"ec2:{test}", "rds:test-db"}
    assert ec2_state(dev) == ec2_state(test) == "stopped"
    assert rds_state("test-db") == "stopped"
    assert ec2_state(prod) == "running"
    assert rds_state("prod-db") == "available"


def test_start_brings_stopped_resources_back():
    dev = make_ec2("dev")
    make_rds("test-db", "test")
    handler.lambda_handler({"action": "stop"}, None)

    result = handler.lambda_handler({"action": "start"}, None)

    assert len(result["succeeded"]) == 2
    assert ec2_state(dev) == "running"
    assert rds_state("test-db") == "available"


def test_dry_run_reports_but_changes_nothing(capsys):
    dev = make_ec2("dev")
    result = handler.lambda_handler({"action": "stop", "dry_run": True}, None)
    assert result["matched"] == [f"ec2:{dev}"]
    assert result["succeeded"] == []
    assert ec2_state(dev) == "running"
    assert "RunCompleted" not in capsys.readouterr().out


def test_running_twice_is_safe():
    make_ec2("dev")
    handler.lambda_handler({"action": "stop"}, None)
    assert handler.lambda_handler({"action": "stop"}, None)["matched"] == []


def test_opt_out_tag_is_respected():
    dev = make_ec2("dev", AutoSchedule="false")
    handler.lambda_handler({"action": "stop"}, None)
    assert ec2_state(dev) == "running"


@pytest.mark.parametrize("event", [{}, {"action": "terminate"}, {"action": None}])
def test_invalid_action_is_rejected(event):
    with pytest.raises(ValueError, match="action must be"):
        handler.lambda_handler(event, None)


def test_dry_run_must_be_boolean():
    # The string "false" is truthy; guessing what it meant would be unsafe.
    with pytest.raises(ValueError, match="dry_run"):
        handler.lambda_handler({"action": "stop", "dry_run": "false"}, None)


@pytest.mark.parametrize("value", ["prod", "dev,Production", " , "])
def test_unsafe_targets_are_refused(monkeypatch, value):
    monkeypatch.setenv("TARGET_ENVIRONMENTS", value)
    with pytest.raises(ValueError):
        handler.lambda_handler({"action": "stop"}, None)


class FakeEc2:
    """Denies one instance so partial failure can be tested."""

    def __init__(self, denied):
        self.denied, self.stopped = denied, []

    def stop_instances(self, InstanceIds):
        if InstanceIds[0] == self.denied:
            raise ClientError({"Error": {"Code": "UnauthorizedOperation"}}, "StopInstances")
        self.stopped += InstanceIds


class FakeRds:
    def stop_db_instance(self, DBInstanceIdentifier):
        pass


def test_one_failure_does_not_block_the_others():
    ec2 = FakeEc2(denied="i-bad")
    succeeded, failed = handler.apply_action("stop", ec2, FakeRds(), ["i-bad", "i-good"], ["db"])
    assert succeeded == ["ec2:i-good", "rds:db"]
    assert failed == [{"resource": "ec2:i-bad", "error": "UnauthorizedOperation"}]


def test_failures_make_the_invocation_fail(monkeypatch, capsys):
    failure = [{"resource": "ec2:i-bad", "error": "UnauthorizedOperation"}]
    monkeypatch.setattr(handler, "apply_action", lambda *_: ([], failure))
    with pytest.raises(handler.SchedulerError):
        handler.lambda_handler({"action": "stop"}, None)
    assert json.loads(capsys.readouterr().out.splitlines()[0])["ResourcesFailed"] == 1


def test_rds_replicas_and_cluster_members_are_skipped():
    base = {
        "DBInstanceStatus": "available",
        "TagList": [{"Key": "Environment", "Value": "dev"}],
    }
    instances = [
        {**base, "DBInstanceIdentifier": "plain"},
        {**base, "DBInstanceIdentifier": "aurora", "DBClusterIdentifier": "c"},
        {**base, "DBInstanceIdentifier": "replica", "ReadReplicaSourceDBInstanceIdentifier": "p"},
        {**base, "DBInstanceIdentifier": "source", "ReadReplicaDBInstanceIdentifiers": ["r"]},
    ]

    class Rds:
        def get_paginator(self, _name):
            return self

        def paginate(self):
            return [{"DBInstances": instances}]

    assert handler.find_rds(Rds(), "stop", {"dev"}) == ["plain"]


class FakeSns:
    def __init__(self, fail=False):
        self.fail, self.sent = fail, []

    def publish(self, **kwargs):
        if self.fail:
            raise ClientError({"Error": {"Code": "AuthorizationError"}}, "Publish")
        self.sent.append(kwargs)


def test_summary_email_content(monkeypatch):
    monkeypatch.setenv("SNS_TOPIC_ARN", "arn:aws:sns:ap-south-1:123456789012:t")
    sns = FakeSns()
    handler.notify(sns, "stop", ["ec2:i-1"], [{"resource": "rds:db", "error": "Denied"}])
    assert sns.sent[0]["Subject"] == "[UC14] Non-prod stop: FAILED"
    assert "ec2:i-1" in sns.sent[0]["Message"] and "rds:db: Denied" in sns.sent[0]["Message"]


def test_email_problem_does_not_fail_the_run(monkeypatch):
    monkeypatch.setenv("SNS_TOPIC_ARN", "arn:aws:sns:ap-south-1:123456789012:t")
    handler.notify(FakeSns(fail=True), "stop", ["ec2:i-1"], [])
