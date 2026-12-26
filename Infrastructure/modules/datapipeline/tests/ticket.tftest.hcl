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