# UC14: Cloud Cost Optimization & Non-Production Scheduling

A college's AWS bill doubled because development and test servers ran all night. This project:

- **tags** every resource and blocks EC2 launches without the required tags
- **stops** dev and test EC2 and RDS at 8 pm every day, and **starts** them at 8 am on weekdays
- **alerts** by email on spending, failures and missed runs
- **reports** costs, savings and right-sizing advice

Everything is built with Terraform and released by GitHub Actions.

## Architecture

```mermaid
flowchart LR
  subgraph GH[GitHub Actions]
    PR[Pull request<br/>test, scan, plan] --> OK{Manual<br/>approval} --> REL[Apply and<br/>blue-green release]
  end
  subgraph AWS[AWS Mumbai, ap-south-1]
    EB[EventBridge Scheduler<br/>stop 8 pm daily<br/>start 8 am Mon-Fri] --> L[Lambda<br/>alias: live]
    subgraph VPC[VPC 10.20.0.0/16, no internet access]
      subgraph A[Private subnet, AZ 1]
        E1[EC2 dev]
      end
      subgraph B[Private subnet, AZ 2]
        E2[EC2 prod<br/>never stopped]
      end
      DB[(RDS test<br/>subnet group: AZ 1 and 2)]
    end
    L -->|stop / start by tag| E1 & DB
    L --> CW[CloudWatch<br/>logs, metrics, alarms]
    L -->|failed runs| Q[SQS dead-letter queue]
    L & CW & BU[AWS Budgets] --> S[SNS, encrypted] --> M[Email]
  end
  REL -->|OIDC, no stored keys| AWS
```

## Design decisions

| Decision | Reason |
|---|---|
| Lambda instead of EventBridge calling EC2 directly | New resources are found by tag, with dry-run, partial-failure handling and reports |
| Stop runs every day, including weekends | AWS restarts a stopped RDS instance after 7 days, so it is stopped again that night |
| Lambda outside the VPC | It only calls AWS APIs. Inside the VPC it would need a paid NAT gateway or endpoints |
| Private subnets with no NAT gateway | Nothing needs the internet, which is both safer and cheaper |
| Blue-green release | The schedule runs twice a day, so a canary would get too little traffic to show anything |
| Production protected three times | Terraform validation, a block in the code, and the IAM policy |
| Two EC2 servers, with RDS as the test resource | Fits a new account's 5 vCPU limit and costs less |
| Single-AZ test database | Multi-AZ would double the cost of something disposable |

### Well-Architected mapping

| Pillar | How |
|---|---|
| Cost optimization | Schedules, budgets, tags, right-sizing |
| Security | Least privilege by tag, OIDC, encryption, password in Secrets Manager |
| Reliability | Retries, dead-letter queue, missed-run alarm, rollback |
| Operational excellence | Infrastructure as code, pipeline, dashboard |
| Performance efficiency | Serverless, Arm-based Lambda |
| Sustainability | Idle servers are switched off |

## Tagging policy

| Tag | Allowed values |
|---|---|
| `Environment` | `dev`, `test`, `prod` (`shared` for common infrastructure) |
| `Owner` | Any name |
| `Project` | `uc14` here |
| `AutoSchedule` (optional) | `false` keeps a resource running |

It is enforced by the IAM policy on the `uc14-developer` role, and by `scripts/check_tags.py` in the
pipeline. Account administrators are not restricted; a real organisation would add Service Control
Policies.

## Repository

| Path | Contents |
|---|---|
| `src/scheduler` | Lambda code |
| `infra/bootstrap` | One-time setup: state bucket, artifact bucket, GitHub roles |
| `infra/main` | Everything else, in six modules |
| `scripts` | Build, release, rollback, tag check, cost reports, demo |
| `tests` | Python tests. Terraform tests are in each `infra` folder |
| `data` | AWS prices and sample data for the cost estimate |
| `docs` | [Cost report](docs/cost-report.md), [demo script](docs/demo-script.md) |

## Run the tests (no AWS account needed)

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt
.venv/bin/pytest
terraform -chdir=infra/main init -backend=false && terraform -chdir=infra/main test
```

## Deploy

You need Terraform 1.11 or newer, AWS CLI v2 signed in as an administrator (not root), and a
**public** GitHub repository, because approval gates on private repositories need a paid plan.

1. Create an empty repository. Find its IDs at `https://api.github.com/repos/OWNER/NAME`.
2. In `infra/bootstrap`, copy `terraform.tfvars.example` to `terraform.tfvars`, fill it in, then run
   `terraform init` and `terraform apply`. Keep the local state file: clean-up needs it.
3. In the GitHub repository settings:
   - create the `production` environment, add yourself as required reviewer, and allow only `main`
   - add the variables shown by `terraform output github_variables`, plus `OWNER_TAG`
   - add the secret `ALERT_EMAIL`
4. Push to `main`, then approve the deployment. Step 3 must be done first, or the first
   deployment will not wait for approval.
5. Confirm the subscription email from AWS.
6. A day or so later, set `activate_cost_tags` to `true` so Cost Explorer can group by tag.

## Operate

```bash
export AWS_REGION=ap-south-1 # needed if your AWS profile uses another region

# Preview, without changing anything
aws lambda invoke --function-name uc14-scheduler:live --cli-binary-format raw-in-base64-out \
  --payload '{"action":"stop","dry_run":true}' /dev/stdout

# Roll back (or use the "Roll back" workflow)
scripts/rollback.sh VERSION

# Replace estimates with real figures, once AWS has them
python scripts/actual_costs.py
```

## Clean up

Run from a laptop, signed in as an administrator. Create `infra/main/terraform.tfvars` from its
example first. Destroy `main` before `bootstrap`, because the bootstrap bucket holds its state.

```bash
terraform -chdir=infra/main init -backend-config="bucket=STATE_BUCKET"
terraform -chdir=infra/main destroy
terraform -chdir=infra/bootstrap destroy
```

This deletes permanently, including the database. The KMS key is removed after AWS's minimum
7-day wait and is not charged during it. Check that nothing is left:

```bash
export AWS_REGION=ap-south-1
aws resourcegroupstaggingapi get-resources --tag-filters Key=Project,Values=uc14 --query "ResourceTagMappingList[].ResourceARN"
```

## Known limits

- Cost figures are estimates until Cost Explorer has data. See the [cost report](docs/cost-report.md).
- The tag rule covers EC2 launches by the developer role, not every AWS service.
- Aurora clusters and RDS instances with read replicas are skipped.
- The deploy role is limited by region and role name, but is still powerful. The approval gate protects it.
