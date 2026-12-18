### Upload watcher module

This module creates three Lambda functions, scoped roles and logs, the
five-minute sweeper schedule, S3 invocation permission, encrypted failure queues
and CloudWatch alarms. The root configuration wires the bucket notification and
API route.

Inputs: `app_name`, `environment`, `artifact_bucket_name`,
`uploads_bucket_name`, `uploads_bucket_arn`, `output_bucket_name`, `tickets_table_name`,
`tickets_table_arn`, `state_machine_arn`, and the 12-digit bucket
`source_account_id` are required. Optional inputs are `artifact_key` (default
`lambdas/upload-watcher.zip`), `artifact_object_version`,
`lambda_log_retention_days` (30), and `alarm_actions` (empty). Publish a
verified arm64 artifact and supply a new S3 object version on every release;
overwriting a key without changing the version will not update Lambda.
Configure alarm actions to notify operators.

Outputs: `function_arns` and `function_names` maps, `status_invoke_arn`,
`watcher_permission_id`, and `failure_queue_arns`/`failure_queue_urls` maps.

The root configuration deliberately blocks notification deployment: the existing
Standard state machine does not accept the watcher's input and the downstream
artifact contracts have not been verified. Implement and test that contract
before removing the guard. Inspect the deployed bucket notification and populate
all `existing_s3_*_notifications` inputs before confirming the review; S3
replaces the entire notification configuration. Verify the Submit artifact
writes upload deadlines, supply an actual frontend origin and verified versioned
artifact, and set upload retention longer than the established processing and
recovery bound. The proxy status handler must return CORS headers on all
responses.

EventBridge retries delivery for up to one hour (three retries), then sends
failures to the delivery queue. Lambda retries asynchronous handler failures
twice for up to one hour and sends failure records to the async queue. Both
queues retain encrypted messages for 14 days; alarms monitor Lambda errors and
throttles, async drops and destination failures, EventBridge delivery failures,
and queue backlog and age. Restrict queue access: failure records can contain
object keys and event data. Avoid logging credentials, URLs, PDF contents or
full queue records.

For recovery, investigate and fix the cause promptly, inspect messages with
authorized access, and use the contained original request payload (not the
Lambda failure envelope) to invoke the appropriate handler asynchronously; for
EventBridge delivery failures invoke the sweeper with the original event. Check
ticket state and pipeline execution first, rely on application conditional
transitions and stable ticket execution names, and delete a queue message only
after confirming successful reconciliation. Never replay arbitrary untrusted
payloads or expose their contents in logs. The sweeper scans the table on every
run, so monitor duration, throttling and scan cost as it grows; the schedule
does not guarantee immediate expiry.