# Demo script (about 10 minutes)

## Before you start

- In every terminal you use, run `export AWS_REGION=ap-south-1`.
- Sign in to AWS and GitHub, and open the `uc14-scheduler` CloudWatch dashboard.
- The servers must be running. If the demo is after 8 pm or at a weekend, start them 15 minutes early
  with the command in step 2, using `start`.
- Keep screenshots of every step as a backup.

## 1. Tagging policy (1 min)

```bash
scripts/demo_tag_policy.sh
```

Expect three `DENIED` lines and one `ALLOWED`. Nothing is launched.

## 2. Scheduler (3 min)

Preview first, then stop for real:

```bash
aws lambda invoke --function-name uc14-scheduler:live --cli-binary-format raw-in-base64-out --payload '{"action":"stop","dry_run":true}' /dev/stdout
```

```bash
aws lambda invoke --function-name uc14-scheduler:live --cli-binary-format raw-in-base64-out --payload '{"action":"stop"}' /dev/stdout
```

Show that dev and test are stopping, **prod is still running**, and the email has arrived.
RDS takes several minutes, so carry on and come back to it.

## 3. Pipeline and rollback (2 min)

Show a finished run: tests, scans, plan, tag check, approval, release. Then run the **Roll back**
workflow with the previous version number and show that the `live` alias moved.

## 4. Failure and recovery (2 min)

Start the servers again first, because a stop with nothing running cannot fail.

Break it by denying the stop permission, then wait about 15 seconds:

```bash
aws iam put-role-policy --role-name uc14-scheduler --policy-name demo-break --policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Deny","Action":"ec2:StopInstances","Resource":"*"}]}'
```

```bash
aws lambda invoke --function-name uc14-scheduler:live --invocation-type Event --cli-binary-format raw-in-base64-out --payload '{"action":"stop"}' /dev/stdout
```

Show the alarm, the email and the message in the dead-letter queue. Then recover:

```bash
aws iam delete-role-policy --role-name uc14-scheduler --policy-name demo-break
```

Run the stop command from step 2 again and show it succeed.

## 5. Costs (2 min)

Show the budgets and the [cost report](cost-report.md). Say clearly that the figures are estimates
from AWS prices and that the college fleet is sample data.
