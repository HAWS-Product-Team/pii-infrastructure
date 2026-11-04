# Concepts we use with API Gateway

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