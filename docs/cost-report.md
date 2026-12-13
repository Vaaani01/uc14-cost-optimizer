# Cost report

> **These are estimates, not billing data.** They are calculated from published AWS
> prices because Cost Explorer needs 24 to 48 hours to show spend by tag.
> Run `scripts/actual_costs.py` to get the real figures once they exist.

Prices: AWS Price List, on-demand, Asia Pacific (Mumbai), retrieved 2026-12-13, in USD, before tax, credits and free tier.

## Method

- Schedule: 8 am to 8 pm, Monday to Friday = 60 of 168 hours a week.
- Non-production compute hours fall by 64.3%.
- Monthly compute = hourly price x 730 hours x share of time running.
- Storage is charged even when a server is stopped, so it never falls.
- Production always runs.
- Lambda, EventBridge Scheduler, SNS, SQS and CloudWatch use is tiny and is left out.

## 1. This project

> **ESTIMATE: the resources this project deploys**

| Resource | Environment | Size | Count | Always on | With schedule | Saving |
|---|---|---|---:|---:|---:|---:|
| uc14-dev-app | dev | t3.micro | 1 | $8.91 | $3.65 | $5.26 |
| uc14-prod-app | prod | t3.micro | 1 | $8.91 | $8.91 | $0.00 |
| uc14-test-db | test | db.t4g.micro | 1 | $17.95 | $8.10 | $9.85 |
| Secrets Manager secret + KMS customer key | shared | - | - | $1.40 | $1.40 | $0.00 |
| **Total per month** | | | | **$37.16** | **$22.05** | **$15.11 (41%)** |

## 2. The college scenario

> **SAMPLE DATA: an invented college fleet, not a real bill**

| Resource | Environment | Size | Count | Always on | With schedule | Saving |
|---|---|---|---:|---:|---:|---:|
| portal | prod | t3.large | 2 | $139.94 | $139.94 | $0.00 |
| portal-db | prod | db.t4g.medium | 1 | $74.42 | $74.42 | $0.00 |
| dev-servers | dev | t3.medium | 4 | $141.76 | $57.66 | $84.10 |
| lab-servers | dev | t3.large | 2 | $139.94 | $55.84 | $84.10 |
| test-servers | test | t3.medium | 3 | $106.32 | $43.25 | $63.07 |
| test-db | test | db.t4g.medium | 1 | $67.87 | $28.45 | $39.42 |
| **Total per month** | | | | **$670.24** | **$399.56** | **$270.68 (40%)** |

### Right-sizing

Rule: if peak CPU is below 20%, go down one size. That is the
CPU level the smaller size can sustain. It keeps 2 vCPUs but has half the memory,
so check memory first (EC2 does not report it by default).
The CPU values are invented samples.

| Resource | Sample peak CPU | Recommendation | Extra saving per month |
|---|---:|---|---:|
| portal | 68% | Keep | $0.00 |
| portal-db | 55% | Keep | $0.00 |
| dev-servers | 61% | Keep | $0.00 |
| lab-servers | 14% | t3.large → t3.medium | $23.36 |
| test-servers | 18% | t3.medium → t3.small | $17.52 |
| test-db | 12% | db.t4g.medium → db.t4g.small | $10.95 |

### Result

| Stage | Monthly cost | Total saving |
|---|---:|---:|
| Always on | $670.24 | - |
| With schedule | $399.56 | 40% |
| With schedule and right-sizing | $347.73 | 48% |
