locals {
  handlers = {
    watcher = { handler = "upload_watcher.lambda_handler.handler", timeout = 30, actions = ["dynamodb:GetItem", "dynamodb:UpdateItem"] }
    sweeper = { handler = "upload_watcher.sweeper.handler", timeout = 60, actions = ["dynamodb:Scan", "dynamodb:UpdateItem"] }
    status  = { handler = "upload_watcher.status_handler.handler", timeout = 10, actions = ["dynamodb:GetItem"] }
  }
  async_handlers = toset(["watcher", "sweeper"])
  tags = {
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

resource "aws_cloudwatch_log_group" "handler" {
  for_each          = local.handlers
  name              = "/aws/lambda/${var.app_name}-upload-${each.key}-${var.environment}"
  retention_in_days = var.lambda_log_retention_days
  tags              = local.tags
}

resource "aws_iam_role" "handler" {
  for_each = local.handlers
  name     = "${var.app_name}-upload-${each.key}-role-${var.environment}"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "lambda.amazonaws.com" } }]
  })
  tags = local.tags
}

resource "aws_iam_role_policy" "handler" {
  for_each = local.handlers
  name     = "${var.app_name}-upload-${each.key}-${var.environment}"
  role     = aws_iam_role.handler[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      { Sid = "Logs", Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.handler[each.key].arn}:*" },
      { Sid = "Tickets", Effect = "Allow", Action = each.value.actions, Resource = var.tickets_table_arn }
      ], [for statement in [
        { Sid = "ListUploads", Effect = "Allow", Action = ["s3:ListBucket"], Resource = var.uploads_bucket_arn, Condition = { StringLike = { "s3:prefix" = "uploads/*" } } },
        { Sid = "StartPipeline", Effect = "Allow", Action = ["states:StartExecution"], Resource = var.state_machine_arn },
        { Sid = "AsyncFailure", Effect = "Allow", Action = ["sqs:SendMessage"], Resource = aws_sqs_queue.failure["async"].arn }
    ] : statement if each.key != "status"])
  })
}

resource "aws_lambda_function" "handler" {
  for_each          = local.handlers
  function_name     = "${var.app_name}-upload-${each.key}-${var.environment}"
  s3_bucket         = var.artifact_bucket_name
  s3_key            = var.artifact_key
  s3_object_version = data.aws_s3_object.artifact.version_id
  handler           = each.value.handler
  runtime           = "python3.12"
  architectures     = ["arm64"]
  memory_size       = 256
  timeout           = each.value.timeout
  role              = aws_iam_role.handler[each.key].arn

  environment {
    variables = merge({ TICKETS_TABLE_NAME = var.tickets_table_name }, each.key == "status" ? {} : {
      UPLOADS_BUCKET_NAME = var.uploads_bucket_name
      OUTPUT_BUCKET_NAME  = var.output_bucket_name
      STATE_MACHINE_ARN   = var.state_machine_arn
    })
  }

  depends_on = [aws_cloudwatch_log_group.handler, aws_iam_role_policy.handler]
  tags       = local.tags
}

resource "aws_lambda_permission" "watcher" {
  statement_id   = "AllowUploadsBucket"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.handler["watcher"].function_name
  principal      = "s3.amazonaws.com"
  source_arn     = var.uploads_bucket_arn
  source_account = var.source_account_id
}

resource "aws_cloudwatch_event_rule" "sweeper" {
  name                = "${var.app_name}-upload-sweeper-${var.environment}"
  schedule_expression = "rate(5 minutes)"
  tags                = local.tags
}

resource "aws_lambda_permission" "sweeper" {
  statement_id  = "AllowSweepSchedule"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.handler["sweeper"].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.sweeper.arn
}

resource "aws_cloudwatch_event_target" "sweeper" {
  rule = aws_cloudwatch_event_rule.sweeper.name
  arn  = aws_lambda_function.handler["sweeper"].arn
  retry_policy {
    maximum_event_age_in_seconds = 3600
    maximum_retry_attempts       = 3
  }
  dead_letter_config {
    arn = aws_sqs_queue.failure["delivery"].arn
  }
  depends_on = [aws_lambda_permission.sweeper, aws_sqs_queue_policy.delivery]
}

resource "aws_sqs_queue" "failure" {
  for_each                  = toset(["async", "delivery"])
  name                      = "${var.app_name}-upload-${each.key}-failure-${var.environment}"
  message_retention_seconds = 1209600
  sqs_managed_sse_enabled   = true
  tags                      = local.tags
}

resource "aws_sqs_queue_policy" "delivery" {
  queue_url = aws_sqs_queue.failure["delivery"].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "EventBridgeDelivery", Effect = "Allow", Principal = { Service = "events.amazonaws.com" },
      Action    = "sqs:SendMessage", Resource = aws_sqs_queue.failure["delivery"].arn,
      Condition = { ArnEquals = { "aws:SourceArn" = aws_cloudwatch_event_rule.sweeper.arn } }
    }]
  })
}

resource "aws_lambda_function_event_invoke_config" "async" {
  for_each                     = local.async_handlers
  function_name                = aws_lambda_function.handler[each.key].function_name
  maximum_event_age_in_seconds = 3600
  maximum_retry_attempts       = 2
  destination_config {
    on_failure {
      destination = aws_sqs_queue.failure["async"].arn
    }
  }
}