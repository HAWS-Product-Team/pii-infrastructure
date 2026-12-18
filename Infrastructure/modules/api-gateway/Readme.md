# Concepts we use with API Gateway

## Status endpoint configuration and verification

The calling configuration must provide `status_lambda_invoke_arn` (the Lambda
API Gateway invoke ARN), `status_lambda_function_name` (the corresponding
function name or qualified ARN), and `frontend_origin` (one HTTP(S) origin,
without a trailing slash). Wire these along with the existing module inputs.
The status function must trust only the authorizer's `ticketId` and return the
status contract without the secret hash. Because the integration is Lambda
proxy, the function must include an `Access-Control-Allow-Origin` header on
all success and error responses that permits the configured frontend origin;
API Gateway cannot add that header to proxy responses. Gateway-generated errors
use the configured origin across the API, including existing routes.

Run `terraform init -backend=false`, `terraform validate`, and `terraform test`
in this directory; the tests use a mocked AWS provider. Before deployment,
wire the inputs in the calling configuration and review an environment plan.
After an authorized apply, verify the root `upload-status` link and send an
unauthenticated `OPTIONS /pii-report-status` request with `Origin` and
`Access-Control-Request-Headers: authorization`; check the CORS headers.
Verify missing/invalid credentials are denied, a valid ticket returns only its
own status, and both Lambda and gateway error responses are readable from the
frontend origin. Use synthetic tickets and do not log credentials. Confirm a
subsequent plan is clean.

## Core API Gateway resources

For a REST API defined with Terraform/OpenTofu, the typical resource chain is:

1. **`aws_api_gateway_rest_api`**  
   Creates the API container and automatically provides the root `/` resource.

2. **`aws_api_gateway_resource`**  
   Creates child paths such as `/users` or `/orders`. Nested paths are built by assigning another resource as `parent_id`.

3. **`aws_api_gateway_method`**  
   Defines an HTTP operation on a path, such as `GET /users` or `POST /orders`. It also configures authorization, request parameters, and API keys.

4. **`aws_api_gateway_integration`**  
   Connects the method to its backend—or implements a mock response.

5. **Response resources, when required**
    - `aws_api_gateway_method_response`: declares responses exposed to the client.
    - `aws_api_gateway_integration_response`: maps a backend or mock response into a method response.

6. **`aws_api_gateway_deployment`**  
   Creates a deployable snapshot of the API configuration. It must be recreated when methods or integrations change.

7. **`aws_api_gateway_stage`**  
   Publishes a deployment under a stage such as `dev` or `prod`. The resulting URL has this general form:

```plain text
https://{api-id}.execute-api.{region}.amazonaws.com/{stage}
```


## Integration types

The `type` on `aws_api_gateway_integration` determines how requests are handled:

- **`MOCK`**  
  API Gateway generates the response without calling a backend. Usually requires request templates, method responses, and integration responses.

- **`AWS_PROXY`**  
  Most commonly used for Lambda proxy integrations. API Gateway sends the full request event to Lambda, and Lambda returns the HTTP status, headers, and body. Explicit response mapping resources generally are not needed.

- **`HTTP_PROXY`**  
  Transparently forwards requests to an HTTP backend, such as an application load balancer or public web service.

- **`AWS`**  
  Non-proxy integration with an AWS service, such as SQS, SNS, DynamoDB, Step Functions, or Lambda. Mapping templates are commonly used to transform requests and responses.

- **`HTTP`**  
  Non-proxy integration with an HTTP backend. API Gateway can transform requests and responses using mapping templates.

## Common supporting resources

Depending on the API, you may also need:

- `aws_lambda_permission` so API Gateway can invoke Lambda.
- `aws_api_gateway_authorizer` for Lambda or Cognito authorization.
- `aws_api_gateway_model` and validators for request validation.
- `aws_api_gateway_gateway_response` for customized API-level errors.
- `aws_api_gateway_domain_name` and base-path mapping for a custom domain.
- IAM roles and policies when API Gateway directly invokes AWS services.
- `OPTIONS` methods and response headers for CORS.

# Updating mock responses with API Gateway

# Troubleshooting

## Problem: I update a mock response but the deployment does not reflect the change
### Solution:
0. There is an eventual consistency in this update.  I've seen it take 10 minutes before the change is live.
So give it ten minutes and then use curl (so you don't need to worry about browser caching) to check:
```bash
curl -i 'https://<base url here>/dev/'
```
The base url is reported in the terraform plan output.

1. First of all, make sure you're saving the change to the mock response.  I suspect IntelliJ isn't saving out the dirty
editor before running the terraform plan.

Other possibilities you can rule out by looking at the terraform apply output.
2. The mock response is not being updated because the deployment is not being redeployed.
3. The deployment is being redeployed but the change is not being reflected because of a race condition.

#### option 2:
Rule this out by looking at your terraform plan/apply output. You should see:
```bash
module.api_gateway.aws_api_gateway_deployment.pii_api_deployment must be replaced
...
module.api_gateway.aws_api_gateway_integration_response.welcome_mock_response will be updated in-place
...
module.api_gateway.aws_api_gateway_stage.pii_api_stage will be updated in-place
...
```

Which resulted in:
```bash
module.api_gateway.aws_api_gateway_deployment.pii_api_deployment: Creation complete
module.api_gateway.aws_api_gateway_stage.pii_api_stage: Modifications complete
```

#### option 3
Perhaps the change in the mock didn't get applied before the deployment was redeployed.
Perhaps we need to add a wait.


```bash
Terraform will perform the following actions:

  # module.api_gateway.aws_api_gateway_deployment.pii_api_deployment must be replaced
+/- resource "aws_api_gateway_deployment" "pii_api_deployment" {
      ~ created_date  = "2026-11-05T13:27:21Z" -> (known after apply)
      ~ execution_arn = "arn:aws:execute-api:us-east-1:226778503410:5m782q7f45/" -> (known after apply)
      ~ id            = "5ofsqq" -> (known after apply)
      ~ invoke_url    = "https://5m782q7f45.execute-api.us-east-1.amazonaws.com/" -> (known after apply)
      ~ triggers      = { # forces replacement
          ~ "redeployment" = "428eb6a54bc0082198346e131b6a2a7910489657" -> "c371d79227dc019df3b8e3270f59d01f46196825"
        }
        # (2 unchanged attributes hidden)
    }

  # module.api_gateway.aws_api_gateway_integration_response.welcome_mock_response will be updated in-place
  ~ resource "aws_api_gateway_integration_response" "welcome_mock_response" {
        id                  = "agir-5m782q7f45-qvnnd6zydj-GET-200"
      ~ response_templates  = {
          ~ "application/json" = jsonencode(
              ~ {
                  ~ messages = [
                      ~ "testing: Official inflation rates don't reflect your life. Build a personal inflation index based on what you actually buy, and see how prices really affect you." -> "Official inflation rates don't reflect your life. Build a personal inflation index based on what you actually buy, and see how prices really affect you.",
                    ]
                    # (1 unchanged attribute hidden)
                }
            )
        }
        # (7 unchanged attributes hidden)
    }

  # module.api_gateway.aws_api_gateway_stage.pii_api_stage will be updated in-place
  ~ resource "aws_api_gateway_stage" "pii_api_stage" {
      ~ deployment_id         = "5ofsqq" -> (known after apply)
        id                    = "ags-5m782q7f45-dev"
        tags                  = {}
        # (14 unchanged attributes hidden)
    }

Plan: 1 to add, 2 to change, 1 to destroy.
```