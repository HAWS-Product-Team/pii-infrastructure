output "check_ticket_lambda_arn" {
  description = "ARN of the check-ticket Lambda function"
  value       = aws_lambda_function.check_ticket.arn
}

output "check_ticket_lambda_invoke_arn" {
  description = "API Gateway invocation URI for authorizer binding"
  value       = aws_lambda_function.check_ticket.invoke_arn
}

output "check_ticket_lambda_function_name" {
  description = "Name of the check-ticket Lambda function"
  value       = aws_lambda_function.check_ticket.function_name
}
