resource "aws_api_gateway_rest_api" "pii_api" {
  name = "${var.app_name}-${var.environment}-api"
}

resource "aws_iam_role" "apigw_sqs_role" {
  name = "${var.app_name}-${var.environment}-apigw-sqs-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"

    Statement = [{
      Effect = "Allow"

      Principal = {
        Service = "apigateway.amazonaws.com"
      }

      Action = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "apigw_sqs_policy" {
  name = "sqs-send-message"
  role = aws_iam_role.apigw_sqs_role.id

  policy = jsonencode({
    Version = "2012-10-17"

    Statement = [{
      Effect = "Allow"

      Action = [
        "sqs:SendMessage"
      ]

      Resource = var.sqs_queue_arn
    }]
  })
}

# Endpoint 1: Welcome Page (Root)
resource "aws_api_gateway_method" "welcome_get" {
  rest_api_id   = aws_api_gateway_rest_api.pii_api.id
  resource_id   = aws_api_gateway_rest_api.pii_api.root_resource_id
  http_method   = "GET"
  authorization = "NONE"
}

# Endpoint 2: Submit Spending History (/spending-history)
resource "aws_api_gateway_resource" "spending_history" {
  rest_api_id = aws_api_gateway_rest_api.pii_api.id
  parent_id   = aws_api_gateway_rest_api.pii_api.root_resource_id
  path_part   = "spending-history"
}

resource "aws_api_gateway_method" "spending_history_post" {
  rest_api_id   = aws_api_gateway_rest_api.pii_api.id
  resource_id   = aws_api_gateway_resource.spending_history.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "spending_history" {
  rest_api_id             = aws_api_gateway_rest_api.pii_api.id
  resource_id             = aws_api_gateway_resource.spending_history.id
  http_method             = aws_api_gateway_method.spending_history_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = var.submit_lambda_invoke_arn
}

resource "aws_lambda_permission" "apigw_submit" {
  statement_id  = "AllowAPIGatewayInvokeSubmit"
  action        = "lambda:InvokeFunction"
  function_name = var.submit_lambda_function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.pii_api.execution_arn}/*/${aws_api_gateway_method.spending_history_post.http_method}${aws_api_gateway_resource.spending_history.path}"
}

# Endpoint 3: Processing Screen (/pii-report-status)
resource "aws_api_gateway_resource" "pii_report_status" {
  rest_api_id = aws_api_gateway_rest_api.pii_api.id
  parent_id   = aws_api_gateway_rest_api.pii_api.root_resource_id
  path_part   = "pii-report-status"
}

# Endpoint 4: pii-report (/pii-report)
resource "aws_api_gateway_resource" "pii_report" {
  rest_api_id = aws_api_gateway_rest_api.pii_api.id
  parent_id   = aws_api_gateway_rest_api.pii_api.root_resource_id
  path_part   = "pii-report"
}

# Check Ticket Lambda Authorizer
resource "aws_api_gateway_authorizer" "ticket_auth" {
  name                             = "TicketAuth"
  rest_api_id                      = aws_api_gateway_rest_api.pii_api.id
  authorizer_uri                   = var.check_ticket_lambda_invoke_arn
  authorizer_credentials           = aws_iam_role.invocation_role.arn
  type                             = "TOKEN"
  identity_source                  = "method.request.header.Authorization"
  authorizer_result_ttl_in_seconds = var.authorizer_cache_ttl_seconds
}

resource "aws_iam_role" "invocation_role" {
  name = "${var.app_name}-${var.environment}-authorizer-invocation-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action = "sts:AssumeRole"
      Effect = "Allow"
      Principal = {
        Service = "apigateway.amazonaws.com"
      }
    }]
  })
}

resource "aws_iam_role_policy" "invocation_policy" {
  name = "default"
  role = aws_iam_role.invocation_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action   = "lambda:InvokeFunction"
      Effect   = "Allow"
      Resource = var.check_ticket_lambda_arn
    }]
  })
}

resource "aws_api_gateway_method" "pii_report_status_get" {
  rest_api_id   = aws_api_gateway_rest_api.pii_api.id
  resource_id   = aws_api_gateway_resource.pii_report_status.id
  http_method   = "GET"
  authorization = "CUSTOM"
  authorizer_id = aws_api_gateway_authorizer.ticket_auth.id
}

resource "aws_api_gateway_integration" "pii_report_status" {
  rest_api_id             = aws_api_gateway_rest_api.pii_api.id
  resource_id             = aws_api_gateway_resource.pii_report_status.id
  http_method             = aws_api_gateway_method.pii_report_status_get.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = var.status_lambda_invoke_arn
}

resource "aws_lambda_permission" "apigw_status" {
  statement_id  = "AllowAPIGatewayInvokeStatus"
  action        = "lambda:InvokeFunction"
  function_name = var.status_lambda_function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.pii_api.execution_arn}/${var.environment}/GET${aws_api_gateway_resource.pii_report_status.path}"
}

resource "aws_api_gateway_method" "pii_report_status_options" {
  rest_api_id   = aws_api_gateway_rest_api.pii_api.id
  resource_id   = aws_api_gateway_resource.pii_report_status.id
  http_method   = "OPTIONS"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "pii_report_status_options" {
  rest_api_id = aws_api_gateway_rest_api.pii_api.id
  resource_id = aws_api_gateway_resource.pii_report_status.id
  http_method = aws_api_gateway_method.pii_report_status_options.http_method
  type        = "MOCK"
  request_templates = {
    "application/json" = "{\"statusCode\": 200}"
  }
}

resource "aws_api_gateway_method_response" "pii_report_status_options" {
  rest_api_id = aws_api_gateway_rest_api.pii_api.id
  resource_id = aws_api_gateway_resource.pii_report_status.id
  http_method = aws_api_gateway_method.pii_report_status_options.http_method
  status_code = "200"
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin"  = true
    "method.response.header.Access-Control-Allow-Headers" = true
    "method.response.header.Access-Control-Allow-Methods" = true
  }
}

resource "aws_api_gateway_integration_response" "pii_report_status_options" {
  rest_api_id = aws_api_gateway_rest_api.pii_api.id
  resource_id = aws_api_gateway_resource.pii_report_status.id
  http_method = aws_api_gateway_method.pii_report_status_options.http_method
  status_code = aws_api_gateway_method_response.pii_report_status_options.status_code
  response_parameters = {
    "method.response.header.Access-Control-Allow-Origin"  = "'${var.frontend_origin}'"
    "method.response.header.Access-Control-Allow-Headers" = "'Content-Type,Authorization'"
    "method.response.header.Access-Control-Allow-Methods" = "'GET,OPTIONS'"
  }
  depends_on = [aws_api_gateway_integration.pii_report_status_options]
}

resource "aws_api_gateway_method" "pii_report_get" {
  rest_api_id   = aws_api_gateway_rest_api.pii_api.id
  resource_id   = aws_api_gateway_resource.pii_report.id
  http_method   = "GET"
  authorization = "CUSTOM"
  authorizer_id = aws_api_gateway_authorizer.ticket_auth.id
}

# Gateway Responses for CORS & Auth Errors
resource "aws_api_gateway_gateway_response" "unauthorized" {
  rest_api_id   = aws_api_gateway_rest_api.pii_api.id
  response_type = "UNAUTHORIZED"
  status_code   = "401"

  response_parameters = {
    "gatewayresponse.header.Access-Control-Allow-Origin"  = "'${var.frontend_origin}'"
    "gatewayresponse.header.Access-Control-Allow-Headers" = "'Content-Type,Authorization'"
  }

  response_templates = {
    "application/json" = "{\"message\": \"Unauthorized\"}"
  }
}

resource "aws_api_gateway_gateway_response" "access_denied" {
  rest_api_id   = aws_api_gateway_rest_api.pii_api.id
  response_type = "ACCESS_DENIED"
  status_code   = "403"

  response_parameters = {
    "gatewayresponse.header.Access-Control-Allow-Origin"  = "'${var.frontend_origin}'"
    "gatewayresponse.header.Access-Control-Allow-Headers" = "'Content-Type,Authorization'"
  }

  response_templates = {
    "application/json" = "{\"message\": \"Access Denied\"}"
  }
}

resource "aws_api_gateway_gateway_response" "default_4xx" {
  rest_api_id   = aws_api_gateway_rest_api.pii_api.id
  response_type = "DEFAULT_4XX"
  response_parameters = {
    "gatewayresponse.header.Access-Control-Allow-Origin"  = "'${var.frontend_origin}'"
    "gatewayresponse.header.Access-Control-Allow-Headers" = "'Content-Type,Authorization'"
  }
}

resource "aws_api_gateway_gateway_response" "default_5xx" {
  rest_api_id   = aws_api_gateway_rest_api.pii_api.id
  response_type = "DEFAULT_5XX"
  response_parameters = {
    "gatewayresponse.header.Access-Control-Allow-Origin"  = "'${var.frontend_origin}'"
    "gatewayresponse.header.Access-Control-Allow-Headers" = "'Content-Type,Authorization'"
  }
}

# Deployment & Stage
resource "aws_api_gateway_deployment" "pii_api_deployment" {
  rest_api_id = aws_api_gateway_rest_api.pii_api.id

  # Hash configured API attributes only, not provider-computed resource state.
  triggers = {
    redeployment = sha1(jsonencode([
      aws_api_gateway_resource.spending_history.path_part,
      aws_api_gateway_resource.pii_report_status.path_part,
      aws_api_gateway_resource.pii_report.path_part,
      [aws_api_gateway_method.welcome_get.http_method, aws_api_gateway_method.welcome_get.authorization],
      [aws_api_gateway_method.spending_history_post.http_method, aws_api_gateway_method.spending_history_post.authorization],
      [aws_api_gateway_method.pii_report_status_get.http_method, aws_api_gateway_method.pii_report_status_get.authorization],
      [aws_api_gateway_method.pii_report_status_options.http_method, aws_api_gateway_method.pii_report_status_options.authorization],
      [aws_api_gateway_method.pii_report_get.http_method, aws_api_gateway_method.pii_report_get.authorization],
      [aws_api_gateway_authorizer.ticket_auth.name, aws_api_gateway_authorizer.ticket_auth.authorizer_uri, aws_api_gateway_authorizer.ticket_auth.authorizer_credentials, aws_api_gateway_authorizer.ticket_auth.type, aws_api_gateway_authorizer.ticket_auth.identity_source, aws_api_gateway_authorizer.ticket_auth.authorizer_result_ttl_in_seconds],
      [aws_api_gateway_gateway_response.unauthorized.response_type, aws_api_gateway_gateway_response.unauthorized.status_code, aws_api_gateway_gateway_response.unauthorized.response_parameters, aws_api_gateway_gateway_response.unauthorized.response_templates],
      [aws_api_gateway_gateway_response.access_denied.response_type, aws_api_gateway_gateway_response.access_denied.status_code, aws_api_gateway_gateway_response.access_denied.response_parameters, aws_api_gateway_gateway_response.access_denied.response_templates],
      [aws_api_gateway_gateway_response.default_4xx.response_type, aws_api_gateway_gateway_response.default_4xx.response_parameters],
      [aws_api_gateway_gateway_response.default_5xx.response_type, aws_api_gateway_gateway_response.default_5xx.response_parameters],
      [aws_api_gateway_integration.welcome_mock.type, aws_api_gateway_integration.welcome_mock.request_templates],
      [aws_api_gateway_method_response.welcome_200.status_code, aws_api_gateway_method_response.welcome_200.response_parameters, aws_api_gateway_method_response.welcome_200.response_models],
      [aws_api_gateway_integration_response.welcome_mock_response.status_code, aws_api_gateway_integration_response.welcome_mock_response.response_parameters, aws_api_gateway_integration_response.welcome_mock_response.response_templates],
      [aws_api_gateway_integration.spending_history.type, aws_api_gateway_integration.spending_history.integration_http_method, aws_api_gateway_integration.spending_history.uri],
      [aws_api_gateway_integration.pii_report_status.type, aws_api_gateway_integration.pii_report_status.integration_http_method, aws_api_gateway_integration.pii_report_status.uri],
      [aws_api_gateway_integration.pii_report_status_options.type, aws_api_gateway_integration.pii_report_status_options.request_templates],
      [aws_api_gateway_method_response.pii_report_status_options.status_code, aws_api_gateway_method_response.pii_report_status_options.response_parameters],
      [aws_api_gateway_integration_response.pii_report_status_options.status_code, aws_api_gateway_integration_response.pii_report_status_options.response_parameters],
      [aws_api_gateway_integration.pii_report_mock.type, aws_api_gateway_integration.pii_report_mock.request_templates],
      [aws_api_gateway_method_response.pii_report_200.status_code, aws_api_gateway_method_response.pii_report_200.response_models],
      [aws_api_gateway_integration_response.pii_report_mock_response.status_code, aws_api_gateway_integration_response.pii_report_mock_response.response_templates]
    ]))
  }

  # Wait for the integrations to be created
  depends_on = [
    aws_api_gateway_integration.welcome_mock,
    aws_api_gateway_integration_response.welcome_mock_response,
    aws_api_gateway_integration.spending_history,
    aws_api_gateway_integration.pii_report_status,
    aws_api_gateway_integration_response.pii_report_status_options,
    aws_api_gateway_integration.pii_report_mock,
    aws_api_gateway_integration_response.pii_report_mock_response,
    aws_api_gateway_gateway_response.unauthorized,
    aws_api_gateway_gateway_response.access_denied,
    aws_api_gateway_gateway_response.default_4xx,
    aws_api_gateway_gateway_response.default_5xx
  ]

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_api_gateway_stage" "pii_api_stage" {
  deployment_id = aws_api_gateway_deployment.pii_api_deployment.id
  rest_api_id   = aws_api_gateway_rest_api.pii_api.id
  stage_name    = var.environment
}