output "function_name" { value = aws_lambda_function.this.function_name }
output "dlq_name" { value = aws_sqs_queue.dlq.name }
output "metric_namespace" { value = local.metric_namespace }
output "lambda_policy_json" { value = data.aws_iam_policy_document.lambda.json }
