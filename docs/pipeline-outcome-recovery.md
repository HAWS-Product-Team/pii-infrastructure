# Pipeline outcome investigation and repair

Terminal status writes are retried, but a ticket can remain active if a write
fails. There is no automatic recovery deadline. Restrict access to pipeline and
Lambda logs: they may contain sensitive data. Do not copy payloads, exception
messages, purchase data or S3 paths into tickets or public channels.

## Investigation

1. Select the correct AWS account, region and environment. Locate the failed
   execution in `/aws/vendedlogs/states/<app>-data-pipeline-<environment>` and
   correlate it with the relevant Lambda logs. Execution-data logging is disabled;
   do not assume input or output payloads are present in CloudWatch logs.
2. Identify the ticket, failed state and intended outcome from the available
   logs. A failed `MarkCompleted` intends `COMPLETED`; a failed
   `MarkInsufficientData` intends `FAILED` / `INSUFFICIENT_DATA`; a failed
   `MarkProcessingFailed` intends `FAILED` / `PROCESSING_FAILED`. Distinguish
   a rejected condition from exhausted transient retries, and distinguish the
   status-write failure from any original stage failure. Check whether a later
   operation already resolved the ticket.
3. For Merge, inspect its logs and confirm whether its own write succeeded.
   `NoValidInputsError` alone does not establish that it succeeded. If the
   intended outcome or ticket cannot be reliably established, escalate; do not
   guess. In particular, do not infer `FAILED_NO_VALID_INPUTS` from a generic
   Merge failure.
4. Read the ticket consistently and confirm it still exists and is
   `STARTING_PIPELINE` or `PROCESSING`. Verify the pipeline is no longer running
   and that the observed outcome belongs to this ticket. If the row is missing
   or terminal, do not recreate or overwrite it. Investigate discrepancies.

## Conditional repair

An authorized operator may perform a DynamoDB `UpdateItem` only after the above
checks. Use the actual table and ticket, and apply the condition atomically:

```text
attribute_exists(#ticket) AND #status IN (:starting, :processing)
```

Map `#ticket` to `ticket_id`, `#status` to `job_status`, and bind `:starting`
and `:processing` to `STARTING_PIPELINE` and `PROCESSING`. Set `job_status` to
the verified outcome. For `FAILED`, set `error_code` to the verified catalog
code; for `COMPLETED` or `FAILED_NO_VALID_INPUTS`, remove `error_code`. Never
write technical error details to the row. If the condition fails, stop and
reinvestigate rather than retrying unconditionally. Read the row again to verify
the repair and record the action without sensitive details.

Before relying on this procedure, exercise it with synthetic data in the target
environment, including failed completion writes, both failure codes, a rejected
condition and a Merge status-write failure. Confirm that logs provide sufficient
evidence; if not, escalate and coordinate an application contract change.