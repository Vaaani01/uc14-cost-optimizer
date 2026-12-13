"""Run the release scripts against a fake aws command. Nothing reaches AWS."""

import os
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent
FAKE_AWS = """#!/usr/bin/env bash
echo "$*" >> "$AWS_LOG"
case "$2" in
  get-alias) echo 1 ;;
  publish-version) echo 2 ;;
  invoke)
    echo "{\\"dry_run\\": true}" > "${@: -1}"
    echo "$SMOKE_RESULT" ;;
esac
"""


@pytest.fixture
def run(tmp_path):
    fake = tmp_path / "aws"
    fake.write_text(FAKE_AWS)
    fake.chmod(0o755)
    log = tmp_path / "log"

    def _run(*command, smoke="None"):
        env = {
            **os.environ,
            "PATH": f"{tmp_path}:{os.environ['PATH']}",
            "AWS_LOG": str(log),
            "SMOKE_RESULT": smoke,
            "ARTIFACTS_BUCKET": "bucket",
            "GIT_SHA": "abc123",
        }
        done = subprocess.run(command, cwd=ROOT, env=env, capture_output=True, text=True)  # noqa: S603
        return done, log.read_text() if log.exists() else ""

    return _run


def test_good_release_moves_the_alias(run):
    done, calls = run("scripts/deploy.sh")
    assert done.returncode == 0, done.stderr
    assert "--name live --function-version 2" in calls
    assert "scheduler/abc123.zip" in calls


def test_failed_smoke_test_keeps_the_old_version(run):
    done, calls = run("scripts/deploy.sh", smoke="Unhandled")
    assert done.returncode == 1
    assert "update-alias" not in calls


def test_rollback_restores_the_requested_version(run):
    done, calls = run("scripts/rollback.sh", "1")
    assert done.returncode == 0
    assert "--function-version 1" in calls


def test_rollback_rejects_bad_input(run):
    done, calls = run("scripts/rollback.sh", "1; echo bad")
    assert done.returncode == 1
    assert calls == ""
