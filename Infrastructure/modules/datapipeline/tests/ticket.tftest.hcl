mock_provider "aws" {
  mock_data "aws_s3_object" {
    defaults = { version_id = "v1" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/test" }
  }
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/test" }
  }
  mock_resource "aws_batch_compute_environment" {
    defaults = { arn = "arn:aws:batch:us-east-1:123456789012:compute-environment/test" }
  }
}

variables {
  artifact_bucket_name        = "artifacts"
  artifact_versioning_enabled = true
  app_name                    = "pii"
  environment                 = "test"
  aws_region                  = "us-east-1"
  existing_vpc_id             = "vpc-test"
  existing_subnet_ids         = ["subnet-a", "subnet-b"]
  tickets_table_name          = "tickets-test"
  tickets_table_arn           = "arn:aws:dynamodb:us-east-1:123456789012:table/tickets-test"
}

run "ticket_contract" {
  command = apply

  assert {
    condition = alltrue([
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.Normalize.Parameters.Payload == { "ticket.$" = "$.ticket", "input-s3-uri.$" = "$.uploads", "output-s3-uri.$" = "$.uploads" },
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.Merge.Parameters.Payload == { "ticket.$" = "$.ticket", "input-s3-uri.$" = "$.uploads", "output-s3-uri.$" = "$.inputCsv" },
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.Normalize.ResultPath == "$.normalizerResult",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.Merge.ResultPath == "$.mergeResult",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.Classify.Parameters.Parameters == { "input_s3_uri.$" = "$.inputCsv", "output_s3_uri.$" = "$.classifiedCsv" },
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.Classify.ResultPath == "$.batchResult",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.CalculatePII.Parameters.Payload == { "ticket.$" = "$.ticket", "input-s3-uri.$" = "$.classifiedCsv", "output-s3-uri.$" = "$.piiReportJson" },
      aws_sfn_state_machine.data_pipeline.logging_configuration[0].include_execution_data == false,
    ])
    error_message = "Pipeline mappings or execution-data logging changed."
  }

  assert {
    condition     = try(aws_lambda_function.merge.environment[0].variables["TICKET_TABLE_NAME"], null) == "tickets-test"
    error_message = "Merge must receive the ticket table name."
  }

  assert {
    condition = anytrue([
      for statement in jsondecode(aws_iam_policy.merge_lambda_policy.policy).Statement :
      try(statement.Effect == "Allow" && toset(statement.Action) == toset(["dynamodb:UpdateItem"]) && toset(statement.Resource) == toset(["arn:aws:dynamodb:us-east-1:123456789012:table/tickets-test"]), false)
    ])
    error_message = "Merge must have only UpdateItem access to the ticket table."
  }

  assert {
    condition = alltrue(flatten([
      for statement in jsondecode(aws_iam_policy.merge_lambda_policy.policy).Statement : [
        for action in statement.Action :
        !startswith(lower(action), "dynamodb:") || (action == "dynamodb:UpdateItem" && toset(statement.Resource) == toset(["arn:aws:dynamodb:us-east-1:123456789012:table/tickets-test"]))
      ]
    ]))
    error_message = "Merge must not have broader DynamoDB permissions."
  }
}

run "pipeline_outcomes" {
  command = apply

  assert {
    condition = try(alltrue([
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.Normalize.Catch[0].Next == "MarkProcessingFailed",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.Merge.Catch[0].ErrorEquals == ["NoValidInputsError"],
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.Merge.Catch[0].Next == "PipelineFailed",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.Merge.Catch[1].Next == "MarkProcessingFailed",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.Classify.Catch[0].Next == "MarkProcessingFailed",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.CalculatePII.Catch[0].ErrorEquals == ["InsufficientDataError"],
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.CalculatePII.Catch[0].Next == "MarkInsufficientData",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.CalculatePII.Catch[1].Next == "MarkProcessingFailed",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States.CalculatePII.Next == "MarkCompleted",
      alltrue(flatten([for name in ["Normalize", "Merge", "Classify", "CalculatePII"] : [for catcher in jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Catch : catcher.ResultPath == "$.failure"]])),
    ]), false)
    error_message = "Pipeline stages must route outcomes without losing the ticket."
  }

  assert {
    condition = try(alltrue([for name, outcome in { MarkCompleted = "COMPLETED", MarkInsufficientData = "INSUFFICIENT_DATA", MarkProcessingFailed = "PROCESSING_FAILED" } : alltrue([
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Resource == "arn:aws:states:::dynamodb:updateItem",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Parameters.TableName == "tickets-test",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Parameters.Key.ticket_id["S.$"] == "$.ticket",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Parameters.ConditionExpression == "attribute_exists(#ticket) AND #status IN (:starting, :processing)",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Parameters.ExpressionAttributeValues[":starting"].S == "STARTING_PIPELINE",
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Parameters.ExpressionAttributeValues[":processing"].S == "PROCESSING",
      name == "MarkCompleted" ? jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Parameters.UpdateExpression == "SET #status = :status REMOVE #code" : jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Parameters.ExpressionAttributeValues[":code"].S == outcome,
      !contains(flatten([for retry in jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Retry : retry.ErrorEquals]), "DynamoDB.ConditionalCheckFailedException"),
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Catch[0].ErrorEquals == ["DynamoDB.ConditionalCheckFailedException"],
      jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Catch[1].ErrorEquals == ["States.ALL"],
      alltrue([for catcher in jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[name].Catch : catcher.ResultPath == "$.statusWriteFailure" && strcontains(jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[catcher.Next].ErrorPath, "$.ticket") && strcontains(jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[catcher.Next].ErrorPath, name) && strcontains(jsondecode(aws_sfn_state_machine.data_pipeline.definition).States[catcher.Next].ErrorPath, outcome)]),
    ])]), false)
    error_message = "Status writes must be guarded, retried safely, and identify failures without payloads."
  }

  assert {
    condition     = anytrue([for statement in jsondecode(aws_iam_policy.step_functions_policy.policy).Statement : try(statement.Effect == "Allow" && toset(statement.Action) == toset(["dynamodb:UpdateItem"]) && toset(statement.Resource) == toset([var.tickets_table_arn]), false)])
    error_message = "Step Functions must have scoped ticket update permission."
  }
}