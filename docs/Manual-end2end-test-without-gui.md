# Manual end-to-end test without a GUI

Use this developer-run procedure for a white-box end2end test the upload of one synthetic PDF and check whether inference starts. 
It does not require the web app. Upload success, pipeline start, inference start, 
and full pipeline completion are distinct milestones.

Where the webapp would leverage browser features to upload and manage headers, and communicate with the APIs,
this test will leverage the AWS CLI to collect configuration data from terraform, then use `curl` to 
upload a synthetic PDF and check whether inference starts.

Configuration tests are interspersed to reveal if the deployed configuration is correct (white-box).

## Before you start

Use an isolated account or environment, a **synthetic, valid PDF**, and a fresh ticket.  
You need:
- AWS CLI, 
- AWS credentials with read access to the relevant resources, 
- `curl`, `jq`, `python3`, and terraform with access to the deployed workspace.

This test will confirm the deployed Submit, watcher, sweeper, Normalize, Merge, and Batch artifacts are compatible. 
The current [Submit handler](https://github.com/HAWS-Product-Team/pii-application/blob/main/backend/submit/src/submit/lambda_handler.py) accepts `files` entries containing `filename` and `fileSizeBytes`, 
and returns `ticketId`, `secret`, and `uploads[].uploadUrl`.  
Its current PDF size limits are 1–15 MiB.

Run the following from the `Infrastructure` directory. Set `AWS_PROFILE` and an absolute PDF path for your environment. 


```bash
set +x
export AWS_PROFILE='<profile>'
PDF='/absolute/path/to/synthetic.pdf'
aws sts get-caller-identity

SUBMIT_URL=$(terraform output -raw spending_history_url)
TABLE=$(terraform output -raw tickets_table_name)
SUBMIT_FN=$(terraform output -raw submit_lambda_function_name)
WATCHER=$(terraform output -json upload_watcher_function_names | jq -r '.watcher')
BUCKET=$(aws lambda get-function-configuration --function-name "$WATCHER" --query 'Environment.Variables.UPLOADS_BUCKET_NAME' --output text)
SM_ARN=$(aws lambda get-function-configuration --function-name "$WATCHER" --query 'Environment.Variables.STATE_MACHINE_ARN' --output text)
printf 'Endpoint: %s\nTable: %s\nBucket: %s\nState machine: %s\n' "$SUBMIT_URL" "$TABLE" "$BUCKET" "$SM_ARN"
```

## Check that the deployed configuration is correct.
Confirm the account, region, endpoint, bucket, table, and state machine are the intended deployed resources. 
Check the bucket notification and the state-machine type:

```bash
aws s3api get-bucket-notification-configuration --bucket "$BUCKET"
aws stepfunctions describe-state-machine --state-machine-arn "$SM_ARN" --query '{name:name,type:type,status:status}'
```

Expect an `uploads/` object-created notification for the intended watcher and a `STANDARD`, `ACTIVE` state machine. 
Also verify the Lambda's S3 invocation permission and the sweeper schedule. 
The precondition in [`Infrastructure/main.tf`](../Infrastructure/main.tf) checks notification review and watcher permission; 
it is **not** the former unconditional block, and does not prove a notification is deployed or the artifacts are 
compatible. Do not change notification configuration during this test.

## 1. Submit and upload

The response contains credentials. The following stores it in a private temporary directory; (do not share the response
over email etc.). 
The URL is passed to `curl` on standard input rather than as a command-line argument, although privileged local 
users may still be able to inspect running processes or files.

```bash
umask 077
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pii-manual.XXXXXXXX")
SIZE=$(python3 -c 'import os,sys; print(os.path.getsize(sys.argv[1]))' "$PDF")
[ "$SIZE" -ge 1048576 ] && [ "$SIZE" -le 15728640 ] || { printf 'PDF must be 1–15 MiB for the current handler\n' >&2; return 1 2>/dev/null || exit 1; }

jq -n --argjson size "$SIZE" '{files:[{filename:"synthetic.pdf",fileSizeBytes:$size}]}' > "$WORK/request.json"
HTTP=$(curl --silent --show-error --output "$WORK/response.json" --write-out '%{http_code}' \
  -H 'Content-Type: application/json' --data-binary "@$WORK/request.json" "$SUBMIT_URL")
printf 'Submit HTTP status: %s\n' "$HTTP"
```

Proceed only on HTTP `200`. The file contains the one-time secret: retain it securely only if needed; 
never paste it into logs or chat. For an error, inspect the response privately; a `400` suggests the manifest or file 
limits, while a `500` requires Submit configuration and logs to be checked.

```bash
TICKET=$(jq -er '.ticketId' "$WORK/response.json")
KEY=$(jq -er '.uploads | if length == 1 then .[0].key else error("expected one upload") end' "$WORK/response.json")
printf 'Ticket: %s\nObject key: %s\n' "$TICKET" "$KEY"

jq -er '.uploads[0].uploadUrl | "url = " + @json' "$WORK/response.json" |
  curl --silent --show-error --config - --upload-file "$PDF" \
    -H 'Content-Type: application/pdf' --output "$WORK/upload-response.txt" \
    --write-out 'Upload HTTP status: %{http_code}\n'
```

Expect upload HTTP `200`. A signed URL expires; a signature error can also mean the content type differs. 
Do not blindly retry submission: each successful submission creates a separate ticket.

## 2. Verify upload and pipeline start

```bash
aws s3api head-object --bucket "$BUCKET" --key "$KEY" \
  --query '{ContentLength:ContentLength,ContentType:ContentType}'
aws dynamodb get-item --table-name "$TABLE" --consistent-read \
  --key "$(jq -nc --arg ticket "$TICKET" '{ticket_id:{S:$ticket}}')" \
  --projection-expression 'ticket_id, job_status, expected_file_count, upload_deadline_at'
```

The object should exist with the expected size and PDF content type. The ticket should initially be `AWAITING_UPLOAD` 
and may advance quickly through `STARTING_PIPELINE` to `PROCESSING`. Those states alone do not prove inference ran.

Find the ticket-named execution; retry after a short wait if it is not present:

```bash
aws stepfunctions list-executions --state-machine-arn "$SM_ARN" \
  --query "executionList[?name=='$TICKET'].[executionArn,status,startDate]" --output table
```

Set `EXEC_ARN` to the exact ARN returned. If there is no execution, check the deployed notification, 
watcher logs and failure queues, IAM permissions, ticket deadline, and the five-field start contract. 
The sweeper is delayed recovery: its five-minute schedule and deadline reconciliation are **not** proof that the 
S3 notification arrived.

## 3. Verify inference

```bash
EXEC_ARN='<execution ARN from previous command>'
aws stepfunctions describe-execution --execution-arn "$EXEC_ARN" \
  --query '{status:status,startDate:startDate,stopDate:stopDate,error:error,cause:cause}'
aws stepfunctions get-execution-history --execution-arn "$EXEC_ARN" \
  --no-include-execution-data --output json > "$WORK/history.json"
jq -r '.events[] | [.id, .timestamp, .type, (.stateEnteredEventDetails.name // .stateExitedEventDetails.name // ""), (.executionFailedEventDetails.error // .taskFailedEventDetails.error // "")] | @tsv' "$WORK/history.json"
```

Look for `Normalize`, then `Merge`, then `Classify` entered events and any failure events. An execution that starts but fails in `Normalize` may have incompatible input: the deployed definition must accept `ticket`, `uploads`, `inputCsv`, `classifiedCsv`, and `piiReportJson`; see [`step_functions.tf`](../Infrastructure/modules/datapipeline/step_functions.tf). For Normalize or Merge failures, inspect the corresponding Lambda logs privately and verify their artifact versions, permissions, and S3 paths. Merge can fail with no valid inputs; a fresh prefix prevents stale CSVs from masking that condition.

Obtain the deployed Classify queue and locate the exact ticket-named job:

```bash
QUEUE=$(aws stepfunctions describe-state-machine --state-machine-arn "$SM_ARN" --query definition --output text | jq -r '.States.Classify.Parameters.JobQueue')
for status in SUBMITTED PENDING RUNNABLE STARTING RUNNING SUCCEEDED FAILED; do
  aws batch list-jobs --job-queue "$QUEUE" --job-status "$status" \
    --query "jobSummaryList[?jobName=='classify-$TICKET'].[jobId,status,createdAt]" --output text
done
```

Set `JOB_ID` from the matching result and inspect it:

```bash
JOB_ID='<matching job ID>'
aws batch describe-jobs --jobs "$JOB_ID" \
  --query 'jobs[0].{status:status,reason:statusReason,startedAt:startedAt,stoppedAt:stoppedAt,logStream:container.logStreamName}'
```

`SUBMITTED`, `PENDING`, `RUNNABLE`, or `STARTING` means the job exists but does **not** establish that inference started. `RUNNING`, or a completed job with a recorded `startedAt`, establishes that its container started; inspect its application logs to confirm the inference code actually began. Use the `logStream` above and the log group configured in the deployed Batch job definition; for example, if it uses `/aws/batch/job`:

```bash
LOG_STREAM='<log stream from describe-jobs>'
aws logs get-log-events --log-group-name '/aws/batch/job' \
  --log-stream-name "$LOG_STREAM" --limit 100
```

Logs can contain sensitive data. If queued, investigate the queue, compute environment, capacity, and job status reason. If failed, inspect the reason and logs before retrying. Batch `SUCCEEDED` is not full pipeline success: `CalculatePII` must also finish, and the Step Functions execution must report `SUCCEEDED`.

## Cleanup and limitations

After recording only safe evidence, remove the private local files created above:

```bash
rm -f "$WORK/request.json" "$WORK/response.json" "$WORK/upload-response.txt" "$WORK/history.json"
rmdir "$WORK"
unset TICKET KEY EXEC_ARN JOB_ID LOG_STREAM
```

Clean up S3 objects or ticket records only after confirming they belong to this test, are no longer in use, and deletion is authorized; account for versioning and retention. Do not delete shared resources or unrelated data.

No AWS calls or deployments were performed while preparing this procedure. Live behavior and deployed artifact compatibility remain unverified until you run it.