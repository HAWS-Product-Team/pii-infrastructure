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

run "status_route" {
  command = apply

  assert {
    condition     = aws_api_gateway_method.pii_report_status_get.authorization == "CUSTOM" && aws_api_gateway_method.pii_report_status_get.authorizer_id == aws_api_gateway_authorizer.ticket_auth.id
    error_message = "Status GET must use the ticket authorizer."
  }
  assert {
    condition     = aws_api_gateway_integration.pii_report_status.type == "AWS_PROXY" && aws_api_gateway_integration.pii_report_status.integration_http_method == "POST" && aws_api_gateway_integration.pii_report_status.uri == var.status_lambda_invoke_arn
    error_message = "Status GET must proxy to the status Lambda."
  }
  assert {
    condition     = aws_lambda_permission.apigw_status.function_name == var.status_lambda_function_name && endswith(aws_lambda_permission.apigw_status.source_arn, "/dev/GET/pii-report-status")
    error_message = "Status Lambda permission must be scoped to the stage and GET route."
  }
  assert {
    condition     = aws_api_gateway_method.pii_report_status_options.authorization == "NONE" && aws_api_gateway_integration.pii_report_status_options.type == "MOCK"
    error_message = "Preflight must not require authorization."
  }
  assert {
    condition     = aws_api_gateway_integration_response.pii_report_status_options.response_parameters["method.response.header.Access-Control-Allow-Origin"] == "'https://example.com'" && strcontains(aws_api_gateway_integration_response.pii_report_status_options.response_parameters["method.response.header.Access-Control-Allow-Headers"], "Authorization") && strcontains(aws_api_gateway_integration_response.pii_report_status_options.response_parameters["method.response.header.Access-Control-Allow-Methods"], "GET")
    error_message = "Preflight must allow the frontend origin, Authorization, and GET."
  }
  assert {
    condition     = contains([for link in jsondecode(aws_api_gateway_integration_response.welcome_mock_response.response_templates["application/json"]).links : link.rel if link.href == "/pii-report-status"], "upload-status")
    error_message = "Root must advertise the upload-status route."
  }
  assert {
    condition     = aws_api_gateway_gateway_response.unauthorized.response_parameters["gatewayresponse.header.Access-Control-Allow-Origin"] == "'https://example.com'" && aws_api_gateway_gateway_response.access_denied.response_parameters["gatewayresponse.header.Access-Control-Allow-Origin"] == "'https://example.com'" && aws_api_gateway_gateway_response.default_5xx.response_parameters["gatewayresponse.header.Access-Control-Allow-Origin"] == "'https://example.com'"
    error_message = "Gateway authorization and server errors must include frontend CORS."
  }
  assert {
    condition = aws_api_gateway_deployment.pii_api_deployment.triggers.redeployment == sha1(jsonencode([
      aws_api_gateway_method.welcome_get,
      aws_api_gateway_method.spending_history_post,
      aws_api_gateway_method.pii_report_status_get,
      aws_api_gateway_method.pii_report_status_options,
      aws_api_gateway_method.pii_report_get,
      aws_api_gateway_authorizer.ticket_auth,
      aws_iam_role_policy.invocation_policy,
      aws_api_gateway_gateway_response.unauthorized,
      aws_api_gateway_gateway_response.access_denied,
      aws_api_gateway_gateway_response.default_4xx,
      aws_api_gateway_gateway_response.default_5xx,
      aws_api_gateway_integration.welcome_mock,
      aws_api_gateway_integration_response.welcome_mock_response,
      aws_api_gateway_integration.spending_history,
      aws_lambda_permission.apigw_submit,
      aws_api_gateway_integration.pii_report_status,
      aws_api_gateway_integration.pii_report_status_options,
      aws_api_gateway_method_response.pii_report_status_options,
      aws_api_gateway_integration_response.pii_report_status_options,
      aws_api_gateway_integration.pii_report_mock,
      aws_api_gateway_integration_response.pii_report_mock_response
    ]))
    error_message = "Deployment must track status and preflight configuration."
  }
}

run "invalid_origin" {
  command = plan

  variables {
    frontend_origin = "*"
  }

  expect_failures = [var.frontend_origin]
}