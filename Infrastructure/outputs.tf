output "submit_lambda_arn" {
  description = "ARN of the submit Lambda function"
  value       = module.submit.submit_lambda_arn
}

output "submit_lambda_invoke_arn" {
  description = "API Gateway invocation ARN for the submit Lambda function"
  value       = module.submit.submit_lambda_invoke_arn
}

output "submit_lambda_function_name" {
  description = "Name of the submit Lambda function"
  value       = module.submit.submit_lambda_function_name
}

output "tickets_table_name" {
  description = "Name of the DynamoDB tickets table"
  value       = module.submit.tickets_table_name
}

output "tickets_table_arn" {
  description = "ARN of the DynamoDB tickets table"
  value       = module.submit.tickets_table_arn
}

output "spending_history_url" {
  description = "Direct endpoint URL for POST /spending-history"
  value       = module.api_gateway.spending_history_endpoint_url
}

output "check_ticket_lambda_arn" {
  description = "ARN of the check-ticket Lambda function"
  value       = module.check_ticket.check_ticket_lambda_arn
}

output "check_ticket_lambda_invoke_arn" {
  description = "API Gateway invocation ARN for the check-ticket Lambda function"
  value       = module.check_ticket.check_ticket_lambda_invoke_arn
}

output "check_ticket_lambda_function_name" {
  description = "Name of the check-ticket Lambda function"
  value       = module.check_ticket.check_ticket_lambda_function_name
}

output "upload_watcher_function_names" {
  description = "Watcher, sweeper, and status Lambda function names"
  value       = module.upload_watcher.function_names
}

output "upload_watcher_failure_queue_urls" {
  description = "Queues containing failed watcher and scheduled invocations"
  value       = module.upload_watcher.failure_queue_urls
}
