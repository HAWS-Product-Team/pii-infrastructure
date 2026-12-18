locals {
  lambda_metrics = merge(
    { for pair in setproduct(keys(local.handlers), ["Errors", "Throttles"]) : "${pair[0]}-${pair[1]}" => { handler = pair[0], metric = pair[1] } },
    { for pair in setproduct(local.async_handlers, ["AsyncEventsDropped", "DestinationDeliveryFailures", "DeadLetterErrors"]) : "${pair[0]}-${pair[1]}" => { handler = pair[0], metric = pair[1] } }
  )
  queue_metrics = { for pair in setproduct(["async", "delivery"], ["ApproximateNumberOfMessagesVisible", "ApproximateAgeOfOldestMessage"]) : "${pair[0]}-${pair[1]}" => { queue = pair[0], metric = pair[1] } }
}

resource "aws_cloudwatch_metric_alarm" "lambda" {
  for_each            = local.lambda_metrics
  alarm_name          = "${var.app_name}-upload-${each.key}-${var.environment}"
  namespace           = "AWS/Lambda"
  metric_name         = each.value.metric
  dimensions          = { FunctionName = aws_lambda_function.handler[each.value.handler].function_name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.alarm_actions
  tags                = local.tags
}

resource "aws_cloudwatch_metric_alarm" "queue" {
  for_each            = local.queue_metrics
  alarm_name          = "${var.app_name}-upload-${each.key}-${var.environment}"
  namespace           = "AWS/SQS"
  metric_name         = each.value.metric
  dimensions          = { QueueName = aws_sqs_queue.failure[each.value.queue].name }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  threshold           = each.value.metric == "ApproximateAgeOfOldestMessage" ? 3600 : 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.alarm_actions
  tags                = local.tags
}

resource "aws_cloudwatch_metric_alarm" "delivery" {
  alarm_name          = "${var.app_name}-upload-sweeper-delivery-failures-${var.environment}"
  namespace           = "AWS/Events"
  metric_name         = "FailedInvocations"
  dimensions          = { RuleName = aws_cloudwatch_event_rule.sweeper.name }
  statistic           = "Sum"
  period              = 300
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = var.alarm_actions
  tags                = local.tags
}