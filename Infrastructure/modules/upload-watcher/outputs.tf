output "function_arns" {
  description = "Lambda ARNs keyed by watcher, sweeper, and status."
  value       = { for name, function in aws_lambda_function.handler : name => function.arn }
}

output "function_names" {
  description = "Lambda names keyed by watcher, sweeper, and status."
  value       = { for name, function in aws_lambda_function.handler : name => function.function_name }
}

output "status_invoke_arn" {
  description = "Status Lambda API Gateway integration URI."
  value       = aws_lambda_function.handler["status"].invoke_arn
}

output "watcher_permission_id" {
  description = "S3 invocation permission ID; bucket notification must depend on the module."
  value       = aws_lambda_permission.watcher.id
}

output "failure_queue_arns" {
  description = "Failure queue ARNs keyed by async and delivery."
  value       = { for name, queue in aws_sqs_queue.failure : name => queue.arn }
}

output "failure_queue_urls" {
  description = "Failure queue URLs keyed by async and delivery."
  value       = { for name, queue in aws_sqs_queue.failure : name => queue.id }
}