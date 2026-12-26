mock_provider "aws" {
  mock_data "aws_s3_object" {
    defaults = { version_id = "v1" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/test" }
  }
  mock_resource "aws_sqs_queue" {
    defaults = { arn = "arn:aws:sqs:us-east-1:123456789012:test" }
  }
  mock_resource "aws_lambda_function" {
    defaults = { arn = "arn:aws:lambda:us-east-1:123456789012:function:test" }
  }
  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:us-east-1:123456789012:rule/test" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:test" }
  }
}

variables {
  app_name                    = "pii"
  environment                 = "test"
  artifact_bucket_name        = "artifacts"
  artifact_versioning_enabled = true
  uploads_bucket_name         = "uploads-bucket"
  uploads_bucket_arn          = "arn:aws:s3:::uploads-bucket"
  output_bucket_name          = "output-bucket"
  tickets_table_name          = "tickets"
  tickets_table_arn           = "arn:aws:dynamodb:us-east-1:123456789012:table/tickets"
  state_machine_arn           = "arn:aws:states:us-east-1:123456789012:stateMachine:pipeline"
  source_account_id           = "123456789012"
}

run "module_contract" {
  command = apply

  assert {
    condition = alltrue([
      aws_lambda_function.handler["watcher"].handler == "upload_watcher.lambda_handler.handler",
      aws_lambda_function.handler["sweeper"].handler == "upload_watcher.sweeper.handler",
      aws_lambda_function.handler["status"].handler == "upload_watcher.status_handler.handler",
      aws_lambda_function.handler["watcher"].timeout == 30,
      aws_lambda_function.handler["sweeper"].timeout == 60,
      aws_lambda_function.handler["status"].timeout == 10,
      alltrue([for f in aws_lambda_function.handler : f.runtime == "python3.12" && f.architectures == tolist(["arm64"]) && f.memory_size == 256 && f.s3_object_version == "v1"]),
      aws_lambda_function.handler["status"].environment[0].variables == tomap({ TICKETS_TABLE_NAME = "tickets" }),
    ])
    error_message = "Lambda configuration does not match the handler contract."
  }

  assert {
    condition = alltrue([
      aws_cloudwatch_event_rule.sweeper.schedule_expression == "rate(5 minutes)",
      aws_lambda_permission.watcher.source_account == "123456789012",
      aws_lambda_permission.watcher.source_arn == "arn:aws:s3:::uploads-bucket",
      aws_cloudwatch_event_target.sweeper.retry_policy[0].maximum_retry_attempts == 3,
      length(aws_lambda_function_event_invoke_config.async) == 2,
      length(aws_sqs_queue.failure) == 2,
    ])
    error_message = "Invocation or bounded failure handling is missing."
  }

  assert {
    condition = alltrue([
      contains(jsondecode(aws_iam_role_policy.handler["watcher"].policy).Statement[1].Action, "dynamodb:GetItem"),
      contains(jsondecode(aws_iam_role_policy.handler["sweeper"].policy).Statement[1].Action, "dynamodb:Scan"),
      jsondecode(aws_iam_role_policy.handler["status"].policy).Statement[1].Action == ["dynamodb:GetItem"],
      jsondecode(aws_iam_role_policy.handler["watcher"].policy).Statement[2].Condition.StringLike["s3:prefix"] == "uploads/*",
      length(jsondecode(aws_iam_role_policy.handler["status"].policy).Statement) == 2,
    ])
    error_message = "IAM permissions differ from the documented scopes."
  }

  assert {
    condition = alltrue([
      length(aws_cloudwatch_metric_alarm.lambda) == 12,
      length(aws_cloudwatch_metric_alarm.queue) == 4,
      aws_cloudwatch_metric_alarm.delivery.metric_name == "FailedInvocations",
    ])
    error_message = "Failure monitoring is incomplete."
  }
}

run "reject_invalid_account" {
  command = plan
  variables {
    source_account_id = "invalid"
  }
  expect_failures = [var.source_account_id]
}