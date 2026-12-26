resource "aws_cloudwatch_log_group" "check_ticket_lambda" {
  name              = "/aws/lambda/${var.app_name}-check-ticket-${var.environment}"
  retention_in_days = var.lambda_log_retention_days

  tags = {
    Name        = "/aws/lambda/${var.app_name}-check-ticket-${var.environment}"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

resource "aws_iam_role" "check_ticket_lambda_role" {
  name = "${var.app_name}-check-ticket-role-${var.environment}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
      }
    ]
  })

  tags = {
    Name        = "${var.app_name}-check-ticket-role-${var.environment}"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

resource "aws_iam_policy" "check_ticket_lambda_policy" {
  name        = "${var.app_name}-check-ticket-policy-${var.environment}"
  description = "IAM policy for check-ticket Lambda to access DynamoDB tickets table and CloudWatch Logs"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "CloudWatchLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = [
          aws_cloudwatch_log_group.check_ticket_lambda.arn,
          "${aws_cloudwatch_log_group.check_ticket_lambda.arn}:*"
        ]
      },
      {
        Sid    = "DynamoDBTicketReadAccess"
        Effect = "Allow"
        Action = [
          "dynamodb:GetItem"
        ]
        Resource = var.tickets_table_arn
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "check_ticket_lambda_policy_attach" {
  role       = aws_iam_role.check_ticket_lambda_role.name
  policy_arn = aws_iam_policy.check_ticket_lambda_policy.arn
}

resource "aws_lambda_function" "check_ticket" {
  function_name = "${var.app_name}-check-ticket-${var.environment}"
  description   = "Check Ticket Lambda authorizer"

  s3_bucket         = var.artifact_bucket_name
  s3_key            = var.check_ticket_lambda_s3_key
  s3_object_version = data.aws_s3_object.artifact.version_id

  handler     = "check_ticket.lambda_handler.handler"
  runtime     = "python3.12"
  memory_size = 256
  timeout     = 10
  role        = aws_iam_role.check_ticket_lambda_role.arn

  architectures = ["arm64"]

  ephemeral_storage {
    size = 512
  }

  environment {
    variables = {
      TICKETS_TABLE_NAME = var.tickets_table_name
      LOG_LEVEL          = var.authorizer_log_level
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.check_ticket_lambda,
    aws_iam_role_policy_attachment.check_ticket_lambda_policy_attach
  ]

  tags = {
    Name        = "${var.app_name}-check-ticket-${var.environment}"
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}
