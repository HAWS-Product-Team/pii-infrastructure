# Story 11 — Check-Ticket Lambda Authorizer Infrastructure

## Summary

As a developer,  
I want to provision the AWS infrastructure required to deploy the `check_ticket` Lambda authorizer 
and integrate it with API Gateway,  
so that requests to protected endpoints (`GET /pii-report-status` and `GET /pii-report`) are cryptographically 
authenticated against DynamoDB ticket credentials with minimal latency, optimal cache utility, 
and zero credential leakage.

---

## Background & Architecture Overview

The PII application utilizes ephemeral, ticket-backed bearer credentials minted during batch upload 
inception (`POST /spending-history`). Unlike persistent session cookies or identity-provider JWTs, access to 
user-specific report statuses and calculated outputs relies on possession of a canonical ULID `ticket_id` 
and a 32-byte CSPRNG secret.

The **Check Ticket** Lambda authorizer (packaged as `check-ticket.zip`) acts as the security perimeter 
for API Gateway REST API endpoints. It validates caller identity against the DynamoDB tickets table before downstream 
handler execution, protecting private financial data while keeping business logic decoupled from authentication mechanics.

### Request Authorization & Downstream Ingestion Flow

```text
Client (Browser / CLI)
  │
  ├─► HTTP GET /pii-report-status or /pii-report
  │   Header: Authorization: Ticket <ticket_id>:<secret>
  │
  ▼
API Gateway REST API (pii-dev-api)
  │
  ├─► [Check Gateway Cache] (TTL: 300s, keyed by Authorization header)
  │     ├── Cache HIT: Reuse cached IAM Allow Policy -> Forward to Integration
  │     └── Cache MISS: Invoke Check Ticket Lambda Authorizer
  │
  ▼
Check Ticket Authorizer Lambda 
  │
  ├─ 1. Parse & validate header: "Ticket <ticket_id>:<secret>" (ULID + base64url secret)
  ├─ 2. Query DynamoDB Tickets Table (GetItem: secret_hash, expires_at)
  ├─ 3. Check expiration (current_time < expires_at)
  ├─ 4. Verify secret hash (constant-time SHA-256 HMAC digest comparison)
  │
  ├── Failure: Raise Exception("Unauthorized") -> API Gateway returns HTTP 401
  └── Success: Return IAM Allow Policy + context.ticketId
        │
        ▼
API Gateway Integration Execution
  │
  └─► Forward request to downstream integration with event.requestContext.authorizer.ticketId
```

### Authorization Header Contract

Incoming requests must present credentials matching the custom scheme:
```http
Authorization: Ticket <ticket_id>:<secret>
```

- **Scheme:** Strictly `Ticket` (case-sensitive, followed by a single ASCII space).
- **Format:** `<ticket_id>:<secret>` delimited by the first colon (`:`).
- **`ticket_id`:** 26-character canonical ULID (Crockford Base32 alphabet).
- **`secret`:** Base64url-encoded string without padding representing the 32 raw bearer secret bytes.

---

## Architectural Decisions & Clarified Insights

The infrastructure design applies core systems-engineering principles to maximize operational throughput, 
maintain clean separation of concerns, and minimize latency and blast radius:

1. **Modular Encapsulation (`modules/check-ticket` vs. `modules/api-gateway`):**
   - The Check Ticket Lambda, its execution IAM role, scoped DynamoDB read policy, and CloudWatch log group are 
   isolated in a dedicated `modules/check-ticket` module (mirroring `modules/submit`).
   - `modules/api-gateway` remains focused strictly on HTTP routing, authorizer registration, 
   method bindings, and stage deployment.
   - This boundary ensures authorizer compute settings (memory, timeout, log retention) 
   can evolve independently from API Gateway routing rules.

2. **Deployment Artifact from S3 (`check-ticket.zip`):**
   - Sourced directly from `s3://pii-data-pipeline-input-dev/lambdas/check-ticket.zip` (parameterized via 
   `${var.uploads_bucket_name}/${var.check_ticket_lambda_s3_key}`).
   - Replaces the legacy mock authorizer (`authorizer.zip` running `nodejs18.x`) with the production-ready 
   Python 3.12 `arm64` implementation.

3. **TOKEN-Type Authorizer with Wildcard Stage Scoping:**
   - Configured as an API Gateway `TOKEN` authorizer using `method.request.header.Authorization` as the identity source.
   - The authorizer generates an IAM policy scoped to a wildcard stage ARN 
   (`arn:aws:execute-api:<region>:<account>:<apiId>/<stage>/*/*`).
   - This design allows a single successful authorization check to grant access across both 
   `/pii-report-status` and `/pii-report` during the cache window without redundant Lambda invocations.

4. **Authorizer Result Caching (Configurable TTL):**
   - API Gateway caches authorizer results using `authorizer_result_ttl_in_seconds` (recommended default: `300` 
   seconds; configurable to `0` for local or staging environments requiring immediate cache invalidation).
   - This eliminates repeated DynamoDB queries during high-frequency client polling of `/pii-report-status`, 
   reducing read capacity unit (RCU) consumption and reducing API response latency to single-digit milliseconds.

5. **Principle of Least Privilege (IAM):**
   - The authorizer execution role is strictly restricted to `dynamodb:GetItem` on the partition key of the 
   tickets table. It possesses no write, update, scan, or query permissions.
   - S3 permissions are completely excluded as the authorizer does not touch statement uploads or report artifacts.

6. **Context Propagation (`context.ticketId`):**
   - The authorizer returns `"context": { "ticketId": "<ticket_id>" }`.
   - Downstream integration handlers receive the authenticated ULID via `event.requestContext.authorizer.ticketId`, 
   eliminating duplicate token parsing and preventing untrusted parameter injection.

7. **Error Standardization & Gateway Responses:**
   - The authorizer raises `Exception("Unauthorized")` on any parsing, expiration, or cryptographic mismatch, 
   which API Gateway translates to `HTTP 401 Unauthorized`.
   - Custom `aws_api_gateway_gateway_response` resources ensure standard CORS headers 
   (`Access-Control-Allow-Origin`, `Access-Control-Allow-Headers`) are returned on `UNAUTHORIZED` (401) and 
   `ACCESS_DENIED` (403) responses, preventing browser frontend lockouts.

---

## Infrastructure Component Specifications

### 1. Check Ticket Lambda Function

- **Resource:** `aws_lambda_function.check_ticket`
- **Function Name:** `${var.app_name}-check-ticket-${var.environment}`
- **Runtime:** `python3.12`
- **Architecture:** `arm64` (AWS Graviton2 for maximum energy and cost efficiency).
- **Handler:** `check_ticket.lambda_handler.handler`
- **Memory Size:** `256 MB` (optimal trade-off between CPU allocation for cryptographic hashing and memory overhead).
- **Timeout:** `10 seconds` (authorizer best practice SLA; DynamoDB lookup and SHA-256 verify take <50 ms).
- **Ephemeral Storage (`/tmp`):** `512 MB`.
- **Code Package:**
  - `s3_bucket`: `var.uploads_bucket_name` (e.g., `pii-data-pipeline-input-dev` or `module.datapipeline.input_bucket_name`)
  - `s3_key`: `var.check_ticket_lambda_s3_key` (default: `"lambdas/ticket_taker.zip"`)
- **Environment Variables:**
  ```hcl
  environment {
    variables = {
      TICKETS_TABLE_NAME = var.tickets_table_name
      LOG_LEVEL          = var.authorizer_log_level # default: "INFO"
    }
  }
  ```

### 2. Check Ticket IAM Role & Policy

- **Role Resource:** `aws_iam_role.check_ticket_lambda_role`
- **Role Name:** `${var.app_name}-check-ticket-role-${var.environment}`
- **Assume Role Policy:** Standard Lambda trust policy (`lambda.amazonaws.com`).
- **Policy Resource:** `aws_iam_policy.check_ticket_lambda_policy`
- **Policy Name:** `${var.app_name}-check-ticket-policy-${var.environment}`
- **Permissions Statement:**
  ```json
  {
    "Version": "2012-10-17",
    "Statement": [
      {
        "Sid": "CloudWatchLogs",
        "Effect": "Allow",
        "Action": [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ],
        "Resource": [
          "${aws_cloudwatch_log_group.check_ticket_lambda.arn}",
          "${aws_cloudwatch_log_group.check_ticket_lambda.arn}:*"
        ]
      },
      {
        "Sid": "DynamoDBTicketReadAccess",
        "Effect": "Allow",
        "Action": [
          "dynamodb:GetItem"
        ],
        "Resource": "${var.tickets_table_arn}"
      }
    ]
  }
  ```

### 3. CloudWatch Log Group

- **Resource:** `aws_cloudwatch_log_group.check_ticket_lambda`
- **Name:** `/aws/lambda/${var.app_name}-check-ticket-${var.environment}`
- **Retention:** `var.lambda_log_retention_days` (default: `3` days in dev).
- **Audit & Privacy Guarantee:** Enforces zero plaintext secret or authorization header logging in stdout.

### 4. API Gateway Authorizer Resource

- **Resource:** `aws_api_gateway_authorizer.ticket_auth`
- **Authorizer Name:** `TicketAuth`
- **Rest API ID:** `aws_api_gateway_rest_api.pii_api.id`
- **Type:** `TOKEN`
- **Authorizer URI:** `aws_lambda_function.check_ticket.invoke_arn`
- **Identity Source:** `method.request.header.Authorization`
- **Result Cache TTL:** `var.authorizer_cache_ttl_seconds` (default: `300` seconds; `0` disables cache).
- **Invocation Authorization:**
  - Configured either via an assumed invocation role 
  (`authorizer_credentials = aws_iam_role.authorizer_invocation_role.arn`) with `lambda:InvokeFunction` permission 
  on the Check Ticket Lambda, or via resource policy `aws_lambda_permission.apigw_authorizer`.
  - Recommended pattern (matching existing `Infrastructure/modules/api-gateway/main.tf`):
    ```hcl
    resource "aws_api_gateway_authorizer" "ticket_auth" {
      name                             = "TicketAuth"
      rest_api_id                      = aws_api_gateway_rest_api.pii_api.id
      authorizer_uri                   = var.check_ticket_lambda_invoke_arn
      authorizer_credentials           = aws_iam_role.invocation_role.arn
      type                             = "TOKEN"
      identity_source                  = "method.request.header.Authorization"
      authorizer_result_ttl_in_seconds = var.authorizer_cache_ttl_seconds
    }
    ```

### 5. API Gateway Method Authorizer Bindings

The authorizer must be explicitly bound to the two protected endpoints, replacing mock authorizer bindings:

#### Endpoint A: Status Poll (`GET /pii-report-status`)
- **Resource:** `aws_api_gateway_method.pii_report_status_get`
- **HTTP Method:** `GET`
- **Authorization:** `CUSTOM`
- **Authorizer ID:** `aws_api_gateway_authorizer.ticket_auth.id`

#### Endpoint B: Final Report Delivery (`GET /pii-report`)
- **Resource:** `aws_api_gateway_method.pii_report_get`
- **HTTP Method:** `GET`
- **Authorization:** `CUSTOM`
- **Authorizer ID:** `aws_api_gateway_authorizer.ticket_auth.id`

#### Deployment Trigger Synchronization
- Update `aws_api_gateway_deployment.pii_api_deployment.triggers.redeployment` to track changes in:
  - `aws_api_gateway_authorizer.ticket_auth`
  - `aws_api_gateway_method.pii_report_status_get`
  - `aws_api_gateway_method.pii_report_get`
  - `aws_iam_role_policy.invocation_policy`

### 6. Gateway Responses for CORS & Auth Errors

To prevent browser frontends from hanging when authorization fails, standard Gateway Responses must attach CORS headers:

```hcl
resource "aws_api_gateway_gateway_response" "unauthorized" {
  rest_api_id   = aws_api_gateway_rest_api.pii_api.id
  response_type = "UNAUTHORIZED"
  status_code   = "401"

  response_parameters = {
    "gatewayresponse.header.Access-Control-Allow-Origin"  = "'*'"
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
    "gatewayresponse.header.Access-Control-Allow-Origin"  = "'*'"
    "gatewayresponse.header.Access-Control-Allow-Headers" = "'Content-Type,Authorization'"
  }

  response_templates = {
    "application/json" = "{\"message\": \"Access Denied\"}"
  }
}
```

---

## Terraform Module Structure

```text
Infrastructure/
├── main.tf                                 # Root module: wires datapipeline, submit, check_ticket, api_gateway
├── variables.tf                            # Adds check_ticket_lambda_s3_key, authorizer_cache_ttl_seconds
├── outputs.tf                              # Exposes check_ticket_lambda_arn
├── modules/
│   ├── check-ticket/                       # New dedicated module
│   │   ├── main.tf                         # Lambda function, IAM execution role & policy, CloudWatch log group
│   │   ├── variables.tf                    # Module inputs (bucket, key, tickets table ARN/name, log retention)
│   │   └── outputs.tf                      # Outputs (lambda_arn, lambda_invoke_arn, function_name)
│   ├── submit/                             # Provides DynamoDB tickets table ARN and name
│   │   └── outputs.tf                      # tickets_table_name, tickets_table_arn
│   ├── api-gateway/
│   │   ├── main.tf                         # Authorizer definition, method bindings, gateway responses
│   │   ├── mocks.tf                        # Status and report mocks (unchanged, waiting for backend stories)
│   │   ├── variables.tf                    # Receives check_ticket_lambda_invoke_arn and lambda_arn
│   │   └── outputs.tf
│   └── datapipeline/
│       └── s3.tf                           # S3 input bucket holding lambdas/ticket_taker.zip
```

### Module Inputs (`modules/check-ticket/variables.tf`)

| Variable Name | Type | Default | Description |
|---|---|---|---|
| `app_name` | `string` | `"pii"` | Application name prefix |
| `environment` | `string` | `"dev"` | Target deployment environment |
| `uploads_bucket_name` | `string` | — | S3 bucket containing the Lambda package |
| `check_ticket_lambda_s3_key` | `string` | `"lambdas/check-ticket.zip"` | S3 key for the ticket-taker Lambda zip artifact |
| `tickets_table_name` | `string` | — | Name of the DynamoDB tickets table |
| `tickets_table_arn` | `string` | — | ARN of the DynamoDB tickets table for IAM scoping |
| `lambda_log_retention_days` | `number` | `3` | CloudWatch log retention period in days |
| `authorizer_log_level` | `string` | `"INFO"` | Python logging level (`INFO`, `DEBUG`, etc.) |

### Module Outputs (`modules/check-ticket/outputs.tf`)

| Output Name | Value | Description |
|---|---|---|
| `check_ticket_lambda_arn` | `aws_lambda_function.check_ticket.arn` | ARN of the check-ticket Lambda function |
| `check_ticket_lambda_invoke_arn` | `aws_lambda_function.check_ticket.invoke_arn` | API Gateway invocation URI for authorizer binding |
| `check_ticket_lambda_function_name`| `aws_lambda_function.check_ticket.function_name`| Name of the check-ticket Lambda function |

### Root Module Wiring (`Infrastructure/main.tf` snippet)

```hcl
module "check_ticket" {
  source = "./modules/check-ticket"

  app_name                   = var.app_name
  environment                = var.environment
  uploads_bucket_name        = module.datapipeline.input_bucket_name
  check_ticket_lambda_s3_key = var.check_ticket_lambda_s3_key
  tickets_table_name         = module.submit.tickets_table_name
  tickets_table_arn          = module.submit.tickets_table_arn
  lambda_log_retention_days  = 3
}

module "api_gateway" {
  source = "./modules/api-gateway"

  app_name                       = var.app_name
  environment                    = var.environment
  sqs_queue_arn                  = aws_sqs_queue.pii_queue.arn
  submit_lambda_invoke_arn       = module.submit.submit_lambda_invoke_arn
  submit_lambda_function_name    = module.submit.submit_lambda_function_name
  check_ticket_lambda_arn        = module.check_ticket.check_ticket_lambda_arn
  check_ticket_lambda_invoke_arn = module.check_ticket.check_ticket_lambda_invoke_arn
  authorizer_cache_ttl_seconds   = var.authorizer_cache_ttl_seconds
}
```

---

## Acceptance Criteria

1. **Terraform Clean Apply:**
   - `terraform validate` and `terraform plan` execute without errors.
   - Running `terraform apply` provisions the check-ticket Lambda function, IAM execution role, CloudWatch log group, 
   API Gateway custom authorizer, and updates method bindings for `/pii-report-status` and `/pii-report`.
   - The legacy mock Node.js authorizer (`authorizer.zip`) is fully decommissioned.

2. **Lambda Package & S3 Origin:**
   - Lambda code loads directly from `s3://${uploads_bucket_name}/lambdas/ticket_taker.zip`.
   - Function runtime is `python3.12`, architecture is `arm64`, memory is `256 MB`, timeout is `10 seconds`.
   - Environment variable `TICKETS_TABLE_NAME` points to the active `${var.app_name}-tickets-${var.environment}` table.

3. **IAM Least Privilege:**
   - Lambda execution role allows `dynamodb:GetItem` exclusively on the tickets table ARN.
   - API Gateway invocation role allows `lambda:InvokeFunction` exclusively on the `check-ticket` Lambda ARN.
   - Zero access granted to S3 objects, Step Functions, or administrative IAM APIs.

4. **API Gateway Authorizer Attachment:**
   - `aws_api_gateway_authorizer.ticket_auth` uses `type = "TOKEN"` and 
   `identity_source = "method.request.header.Authorization"`.
   - `GET /pii-report-status` has `authorization = "CUSTOM"` and references `ticket_auth`.
   - `GET /pii-report` has `authorization = "CUSTOM"` and references `ticket_auth`.
   - Unauthenticated endpoint `GET /` and session initiation endpoint `POST /spending-history` remain `authorization = "NONE"`.

5. **Authorizer Policy Scoping & Caching:**
   - The authorizer generates an IAM policy scoped to the wildcard stage ARN 
   (`arn:aws:execute-api:<region>:<account>:<apiId>/<stage>/*/*`).
   - Authenticating against `/pii-report-status` populates the cache; immediate subsequent requests to `/pii-report` 
   succeed without a secondary Lambda invocation.
   - Cache TTL is configurable via `authorizer_cache_ttl_seconds` (default: 300 seconds).

6. **End-to-End Verification Scenarios:**
   - **Valid Ticket & Secret:** Sending `Authorization: Ticket <ticket_id>:<secret>` for an active ticket returns 
   HTTP 200 (or the expected downstream mock/backend response) with valid CORS headers.
   - **Invalid Secret:** Sending an altered secret returns `HTTP 401 Unauthorized`.
   - **Expired Ticket:** Sending a ticket where `expires_at <= current_time` returns `HTTP 401 Unauthorized`.
   - **Malformed / Missing Header:** Omitting the `Authorization` header or presenting an invalid scheme 
   (e.g., `Bearer <token>`) returns `HTTP 401 Unauthorized`.
   - **Non-Existent Ticket:** Presenting an unknown ULID returns `HTTP 401 Unauthorized`.

7. **Zero Credential Leakage:**
   - CloudWatch logs for `/aws/lambda/${var.app_name}-check-ticket-${var.environment}` contain `ticket_id` for 
   traceability, but strictly omit raw secrets, authorization headers, and computed hash digests.

---

## Architectural Considerations & Open Design Questions

2. **Module Placement Trade-Off:**
   - *Option A (Dedicated Module `modules/check-ticket`):* Mirrors `modules/submit`, achieving clean separation of 
   authorizer compute from API Gateway route definitions.
   - *Option B (Inline in `modules/api-gateway`):* Places the Lambda function directly alongside 
   `aws_api_gateway_authorizer` in `modules/api-gateway`.
   - **Recommendation:** Option A is recommended to maintain symmetry with `modules/submit`, minimize blast radius, 
   and facilitate independent testing and role management.

3. **Cache Invalidation in Non-Prod Environments:**
   - While a 300-second TTL maximizes production efficiency, developers testing ticket expiration or status changes 
   may prefer an immediate response cycle.
   - **Recommendation:** Expose `authorizer_cache_ttl_seconds` in `terraform.tfvars`, defaulting to `300` 
   in production and `0` in active local development test runs.
