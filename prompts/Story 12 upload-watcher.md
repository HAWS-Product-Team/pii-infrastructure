# Story 12 — Upload Watcher Infrastructure

## Summary

As a developer, I want to deploy the upload-watcher Lambda handlers and connect them to S3, the tickets table, Step Functions, and the protected status API, so that completed uploads start the data pipeline and incomplete uploads expire safely.

## Background & Architecture Overview

The upstream [upload-watcher deployment guide](https://github.com/HAWS-Product-Team/pii-application/blob/main/backend/upload-watcher/upload_watcher_deployment.md) describes one Python package containing three handlers. Submit creates an `AWAITING_UPLOAD` ticket with an expected file count and upload deadline and returns presigned upload URLs.

```text
Submit -> S3 uploads/<ticketId>/... -> S3 ObjectCreated -> watcher
                                                            |
EventBridge (every 5 minutes) -> sweeper -------------------+
                                                            |
                  tickets table <-> reconciliation -> Standard Step Functions

Client -> GET /pii-report-status -> ticket authorizer -> status handler -> tickets table
```

The watcher counts PDF objects under the ticket prefix, including only objects uploaded by the deadline when one exists. On completion it conditionally advances `AWAITING_UPLOAD` to `STARTING_PIPELINE`, starts the pipeline, and conditionally advances to `PROCESSING`. The execution name is the ticket ID; the input is `{"input-s3-uri":"s3://<uploads-bucket>/uploads/<ticketId>"}`. `ExecutionAlreadyExists` is treated as an accepted start. Other start failures remain retryable via a later event or sweep.

The sweeper reconciles expired awaiting tickets before marking incomplete ones `UPLOAD_EXPIRED` and retries `STARTING_PIPELINE` tickets. Legacy rows without `upload_deadline_at` must not be expired based on DynamoDB TTL. TTL is eventual cleanup, not a deadline transition.

### Why three handlers?

Yes: the status Lambda answers authenticated status requests from the web API. It reads the caller's ticket from DynamoDB and returns its current status; it does not watch uploads or start the pipeline. The watcher responds to S3 upload events, while the sweeper periodically reconciles tickets that need another attempt or have reached their deadline. All three are handlers in the same deployment package, deployed as separate Lambda functions.

## Architectural Decisions & Clarified Insights

1. **Artifact name:** The issue calls the artifact `file-uploader.zip`, but the upstream build script produces `upload-watcher.zip`. Use `lambdas/upload-watcher.zip` as the configurable default; allow an explicitly supplied S3 key for a renamed artifact. Verify the archive and handlers before deployment rather than assuming these names refer to the same package.
2. **Reuse existing resources:** Use `module.datapipeline.input_bucket_name`, `input_bucket_arn`, and `state_machine_arn`, plus `module.submit.tickets_table_name` and `tickets_table_arn`. Do not create another bucket, tickets table, or pipeline.
3. **Single notification owner:** S3 permits one notification configuration per bucket. Manage all existing and new destinations in one Terraform `aws_s3_bucket_notification` resource; do not overwrite existing notifications. Avoid circular module dependencies when wiring the watcher ARN and S3 invocation permission.
4. **Standard workflow:** Confirm the existing state machine is Standard and accepts the input contract before wiring. Do not silently substitute Express; ticket-named start idempotency is required. The pipeline's downstream input prefix expectations must match `uploads/<ticketId>`.
5. **Least privilege and recovery:** Separate roles for the three handlers. Use conditional transitions and ticket-named executions supplied by the application, not infrastructure-side deduplication. Configure bounded asynchronous failure handling and monitoring; do not claim S3 delivers exactly once.
6. **Trusted status identity:** The status handler uses the authorizer's `ticketId`, not a client-provided ID. Keep the existing ticket authorizer on the status GET, and allow unauthenticated CORS preflight.

### Standard, Express, and idempotency

Standard and Express are two AWS Step Functions workflow types; Express is designed for high-volume, short-duration workloads, not a different programming language or framework. Idempotency means that repeating the same operation has the same intended effect as doing it once. Here, S3 can deliver duplicate notifications and a start request can be retried after an uncertain response, so retries must not start a second pipeline execution for the same ticket.

For a Standard workflow, `StartExecution` with the same execution name and input as a currently running execution returns the original response instead of starting another execution. If the execution has closed, or the same name is used with different input, Step Functions returns `ExecutionAlreadyExists`; names can be reused after 90 days. Express `StartExecution` does not provide this idempotency. The application uses the ticket ID as the execution name and treats `ExecutionAlreadyExists` as an accepted start, alongside conditional ticket transitions. This protects the start operation within those limits; it does not make S3 delivery or every downstream side effect exactly once. Ticket IDs and execution inputs must remain stable across retries, and ticket IDs must not be reused for a different job within the name-reuse window.

### What unauthenticated CORS preflight means

When a browser-based frontend on another origin wants to send the status GET with an `Authorization` header, the browser first sends an `OPTIONS` preflight asking whether that origin, method, and header are allowed. The preflight does not carry the ticket credential, so API Gateway must answer it without requiring the ticket authorizer. It returns CORS permission headers, not ticket status or sensitive data. If the browser accepts that response, it sends the actual GET with its credential; the GET still requires the authorizer. CORS controls browser access, not authentication or protection against direct non-browser requests.

## Infrastructure Component Specifications

### 1. Lambda Functions and Artifact

Deploy the same S3 package to three functions using Python `3.12`, `arm64`, and `256 MB` memory. Use names prefixed with `${var.app_name}` and suffixed with `${var.environment}`; create a log group for each with configurable retention, following existing module conventions.

| Function | Handler | Timeout | Environment variables |
|---|---|---:|---|
| Watcher | `upload_watcher.lambda_handler.handler` | 30 seconds | `TICKETS_TABLE_NAME`, `UPLOADS_BUCKET_NAME`, `STATE_MACHINE_ARN` |
| Sweeper | `upload_watcher.sweeper.handler` | 60 seconds | `TICKETS_TABLE_NAME`, `UPLOADS_BUCKET_NAME`, `STATE_MACHINE_ARN` |
| Status | `upload_watcher.status_handler.handler` | 10 seconds | `TICKETS_TABLE_NAME` |

The upstream `build_n_package_lambda.sh` builds `upload-watcher.zip` for Linux arm64 with locked production dependencies. Publish the verified artifact to the configured S3 bucket/key before apply. Parameterize an object version or other explicit artifact change indicator so updating the package reliably updates all three functions; overwriting an unchanged key alone is not a deployment mechanism.

### 2. IAM and Logging

Give each Lambda a Lambda service trust policy and log-stream/write permissions limited to its log group. Scope application permissions as follows:

| Role | Permissions |
|---|---|
| Watcher | `dynamodb:GetItem`, `dynamodb:UpdateItem` on the tickets table; `s3:ListBucket` on the input bucket with `s3:prefix` restricted to `uploads/*`; `states:StartExecution` on the state machine |
| Sweeper | `dynamodb:Scan`, `dynamodb:UpdateItem` on the tickets table; the same scoped S3 list and state-machine start permissions |
| Status | `dynamodb:GetItem` on the tickets table only |

Do not grant object read/write, table-wide administrative actions, or unrelated state-machine permissions. Keep credentials, authorization headers, presigned URLs and PDF contents out of logs. Monitor Lambda errors, throttles, async failures, sweeper failures and age/backlog of failed events; document an operational replay procedure that does not expose sensitive data.

### 3. S3 Notification and Scheduled Reconciliation

- Configure `s3:ObjectCreated:*` on the input bucket with prefix `uploads/` to invoke the watcher. Do not restrict the suffix to `.pdf`: the handler performs case-insensitive PDF filtering.
- Add `aws_lambda_permission` for `s3.amazonaws.com`, scoped to the bucket ARN and source account; ensure permission exists before applying the bucket notification. Preserve all existing destinations and avoid overlapping filter conflicts.
- Create an EventBridge rule with `rate(5 minutes)`, a target for the sweeper, and a Lambda permission restricted to that rule ARN. Configure retry/failure handling appropriate to both EventBridge delivery and Lambda asynchronous execution, with appropriately scoped destination permissions and alarms.
- The sweeper performs a paginated table scan on each run; document its cost and timeout implications as ticket volume grows. Do not rely on the schedule for immediate expiry.

### 4. Protected Status Route

Replace the existing mock integration for `GET /pii-report-status` with Lambda proxy integration to the status handler. Keep the ticket authorizer and its trusted `requestContext.authorizer.ticketId`; permit API Gateway invocation scoped to the intended API/stage/method. Preserve or update the API deployment trigger so integration and method changes are deployed.

Add an API-root `upload-status` relation pointing to this route, preserving existing links. Configure unauthenticated `OPTIONS` and CORS for the actual frontend origin and `Authorization` header, including relevant gateway error responses. Return the handler's status contract (`jobStatus`, optional `uploadDeadlineAt` and `expectedFileCount`) without exposing the secret hash. Do not break other API routes.

### 5. Submit and Retention Prerequisites

Deploy a compatible Submit artifact that persists `upload_deadline_at`; configure `PRESIGNED_EXPIRY_SECONDS < UPLOAD_DEADLINE_SECONDS < TICKET_TTL_SECONDS` (upstream defaults: 900, 3600, 86400 seconds). Inspect existing Submit Terraform and add the deadline variable/configuration if needed. Do not infer deadlines for legacy rows.

Review the input bucket lifecycle rule and ensure its upload retention exceeds the maximum pipeline processing and recovery period. The sweeper does not delete partial objects. Preserve encryption, public access controls, CORS, and unrelated lifecycle rules.

## Terraform Module Structure

```text
Infrastructure/
  main.tf, variables.tf, outputs.tf   # wire and expose the new resources
  modules/upload-watcher/             # three Lambdas, roles, logs, schedule and permissions
  modules/datapipeline/                # existing input bucket and Standard pipeline; notification ownership
  modules/submit/                      # existing tickets table and deadline configuration
  modules/api-gateway/                 # protected status integration, root link, CORS and deployment
```

Use module inputs for app/environment, artifact bucket/key and optional object version, bucket ARN/name, table ARN/name, state machine ARN, and log retention. Expose function ARNs and names needed for wiring and operations. Keep dependency direction acyclic; place bucket notification at the root or with the existing bucket owner as appropriate for the actual module dependencies. Follow existing tagging and Terraform provider conventions.

## Acceptance Criteria

1. `terraform fmt -check -recursive`, `terraform validate`, and a reviewed plan succeed; apply creates the three correctly configured Lambdas, scoped roles/log groups, S3 notification, schedule, permissions, and status integration without replacing unrelated infrastructure.
2. An upload outside `uploads/` does not invoke the watcher. Uploading fewer than the expected PDFs leaves a ticket awaiting upload; completing the batch starts the Standard state machine with the exact input and ticket-named execution. Duplicate notifications and ambiguous starts do not create a second execution.
3. A sweep retries a `STARTING_PIPELINE` ticket; an incomplete batch at its deadline becomes `UPLOAD_EXPIRED`, while a complete batch is started. A legacy ticket without a deadline is not automatically expired. Conditional races do not regress a later status.
4. A valid authorized request returns the caller's status and supported optional fields; missing/invalid credentials are denied, another ticket ID supplied by the caller is ignored, and CORS preflight succeeds without credentials. The root link discovers the route.
5. IAM inspection confirms each role and invocation permission has only the documented scope. No secrets or upload contents appear in logs. Monitoring and failure-recovery paths are configured and documented.
6. Artifact version changes cause all three functions to update; a second plan without changes is clean. Existing notifications, lifecycle policies, routes, and authorizer behavior remain intact.

## Implementation & Verification Guidance

1. Inspect the current Terraform and upstream handler/deployment contract, including API-root response and state-machine input. Resolve any incompatible artifact or pipeline contract before applying changes.
2. Add focused tests first for notification wiring, schedule, IAM scopes, function configuration, API integration, deployment trigger and deadline configuration; demonstrate failure before implementing. Use the repository's available Terraform test conventions and cover error/negative paths.
3. Implement module wiring and deployment changes incrementally. Run formatting, validation and targeted tests; review a plan in the intended environment. Never apply or upload an artifact without appropriate authorization and credentials.
4. In an isolated environment, exercise complete, incomplete, duplicate, retry, legacy and authorized/unauthorized status cases with synthetic PDFs and tickets. Verify a clean subsequent plan and record evidence without exposing credentials. Clean up only test resources explicitly created for this verification.

## Sources

- [Upstream upload-watcher directory](https://github.com/HAWS-Product-Team/pii-application/tree/main/backend/upload-watcher)
- [Deployment and local validation](https://github.com/HAWS-Product-Team/pii-application/blob/main/backend/upload-watcher/upload_watcher_deployment.md)
- [Package build script](https://github.com/HAWS-Product-Team/pii-application/blob/main/backend/upload-watcher/build_n_package_lambda.sh)
- [Step Functions StartExecution API](https://docs.aws.amazon.com/step-functions/latest/apireference/API_StartExecution.html)
- [API Gateway CORS for REST APIs](https://docs.aws.amazon.com/apigateway/latest/developerguide/how-to-cors.html)

## New Requirements: Pipeline Start Input

These requirements are **not yet implemented**. They supersede the single `input-s3-uri` input described above. The watcher and sweeper must both start the existing state machine with the same five-field JSON input:

```json
{
  "uploads": "s3://<input-bucket>/uploads/<ticket-number>/",
  "ticket": "<ticket-number>",
  "inputCsv": "s3://<input-bucket>/<ticket-number>/purchase_data.csv",
  "classifiedCsv": "s3://<input-bucket>/<ticket-number>/classified.csv",
  "piiReportJson": "s3://<output-bucket>/<ticket-number>/pii-report.json"
}
```

### Infrastructure changes

- Pass `module.datapipeline.output_bucket_name` to the upload-watcher module through a new `output_bucket_name` input. Expose it as `OUTPUT_BUCKET_NAME` in both the watcher and sweeper Lambda environments; retain `UPLOADS_BUCKET_NAME` for the input bucket.
- Deploy a compatible application artifact for both handlers. Keep the existing S3 notification Terraform precondition in place until the start contract and downstream paths are reconciled and verified end to end.

### Application changes

- For an S3 object-created event, decode and validate the object key under `uploads/<ticket-number>/`, extract the ticket number, and use the input bucket and configured output bucket to construct the five fields above. The event names an object, not just the ticket prefix. Preserve the trailing slash on `uploads`.
- Have the sweeper construct the identical input from the ticket being reconciled and the configured bucket names, including on retries. Both handlers must use the ticket number as the execution name; the execution name does not populate the `ticket` input field.
- Keep the input and execution name stable across retries and preserve the existing conditional transitions and handling of `ExecutionAlreadyExists`. Start only when the required uploads are complete; expire incomplete uploads at the deadline instead.
- Add tests for both handlers' exact inputs, encoded and invalid S3 keys, retries, and missing bucket configuration. Verify with the deployed pipeline artifacts that the upload prefix and derived CSV/report paths are accepted and produced as intended; configuring a bucket does not itself create these objects.