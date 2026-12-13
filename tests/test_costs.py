import actual_costs
import cost_report
import pytest

PRICES = {"hourly": {"t3.large": 0.10, "t3.medium": 0.05}, "gb_month": {"ebs_gp3": 0.10}}


def resource(**changes):
    base = {"name": "x", "environment": "dev", "size": "t3.large", "count": 1, "storage_gb": 10}
    return {**base, **changes}


def test_schedule_cuts_compute_but_not_storage():
    row = cost_report.cost_row(resource(), PRICES)
    assert row["before"] == pytest.approx(73 + 1)
    assert row["scheduled"] == pytest.approx(73 * 60 / 168 + 1)


def test_production_is_never_scheduled():
    row = cost_report.cost_row(resource(environment="prod"), PRICES)
    assert row["scheduled"] == row["before"]


@pytest.mark.parametrize(("cpu", "target"), [(19, "t3.medium"), (20, "t3.large"), (90, "t3.large")])
def test_right_sizing_rule(cpu, target):
    assert cost_report.cost_row(resource(sample_peak_cpu=cpu), PRICES)["target"] == target


def test_report_is_labelled_and_up_to_date():
    report = cost_report.build(
        cost_report.load("prices.json"),
        cost_report.load("project_fleet.json"),
        cost_report.load("sample_college_fleet.json"),
    )
    assert "These are estimates, not billing data" in report
    assert "SAMPLE DATA" in report
    saved = (cost_report.ROOT / "docs" / "cost-report.md").read_text(encoding="utf-8")
    assert saved == report, "Run scripts/cost_report.py again"


class FakeCostExplorer:
    def get_cost_and_usage(self, **kwargs):
        def group(key, amount):
            return {"Keys": [key], "Metrics": {"UnblendedCost": {"Amount": amount}}}

        if "NextPageToken" in kwargs:
            return {"ResultsByTime": [{"Groups": [group("Environment$dev", "0.25")]}]}
        groups = [group("Environment$dev", "0.50"), group("Environment$", "0.10")]
        return {"ResultsByTime": [{"Groups": groups}], "NextPageToken": "more"}


def test_actual_costs_add_up_across_pages():
    costs = actual_costs.cost_by_environment(FakeCostExplorer(), "2026-12-01", "2026-12-14")
    assert costs == pytest.approx({"dev": 0.75, "(untagged)": 0.10})


def test_actual_report_is_honest_when_empty():
    report = actual_costs.build({}, [("app", "t3.micro", None, 0)], "a", "b")
    assert "No data yet" in report and "no data" in report
