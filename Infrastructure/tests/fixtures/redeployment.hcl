mock_provider "aws" {
  mock_resource "aws_api_gateway_rest_api" {
    defaults = { execution_arn = "arn:aws:execute-api:us-east-1:123456789012:api" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/test" }
  }
}

override_resource {
  target = aws_api_gateway_resource.pii_report_status
  values = { path = "/pii-report-status" }
}

variables {
  app_name                       = "test"
  environment                    = "dev"
  sqs_queue_arn                  = "arn:aws:sqs:us-east-1:123456789012:test"
  submit_lambda_invoke_arn       = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/submit/invocations"
  submit_lambda_function_name    = "submit"
  check_ticket_lambda_arn        = "arn:aws:lambda:us-east-1:123456789012:function:authorizer"
  check_ticket_lambda_invoke_arn = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/authorizer/invocations"
  status_lambda_invoke_arn       = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/status/invocations"
  status_lambda_function_name    = "status"
  frontend_origin                = "https://example.com"
}

run "baseline" {
  command = apply
}

run "unchanged_configuration" {
  command = plan

  assert {
    condition     = aws_api_gateway_deployment.pii_api_deployment.triggers.redeployment == run.baseline.test_redeployment_trigger
    error_message = "An unchanged configuration must retain its deployment trigger after apply."
  }
}

run "changed_frontend_origin" {
  command = plan
  variables {
    frontend_origin = "https://other.example.com"
  }
  assert {
    condition     = aws_api_gateway_deployment.pii_api_deployment.triggers.redeployment != run.baseline.test_redeployment_trigger
    error_message = "Changing CORS responses must change the deployment trigger."
  }
}

run "changed_authorizer_ttl" {
  command = plan
  variables {
    authorizer_cache_ttl_seconds = 42
  }
  assert {
    condition     = aws_api_gateway_deployment.pii_api_deployment.triggers.redeployment != run.baseline.test_redeployment_trigger
    error_message = "Changing authorizer configuration must change the deployment trigger."
  }
}

run "changed_status_integration" {
  command = plan
  variables {
    status_lambda_invoke_arn = "arn:aws:apigateway:us-east-1:lambda:path/2015-03-31/functions/other-status/invocations"
  }
  assert {
    condition     = aws_api_gateway_deployment.pii_api_deployment.triggers.redeployment != run.baseline.test_redeployment_trigger
    error_message = "Changing an integration URI must change the deployment trigger."
  }
}