**Story 12.5 — Pass the Ticket to PDF Normalization**

**User Story**

As a pipeline operator, I want the state machine to pass the ticket explicitly to `pdf2csv` and configure Merge’s no-input status update, so the pipeline uses the same ticket identity and reports jobs with no valid inputs correctly.

**Context and Scope**

The intended contract uses a canonical 26-character uppercase ULID and `s3://<bucket>/uploads/<ticket>/`.
Story 12 specifies a five-field watcher and sweeper input (`ticket`, `uploads`, `inputCsv`, `classifiedCsv`, and `piiReportJson`).
Application behavior work is already complete; use the documented contract as the basis for this infrastructure change.

**Agent scope and developer handoff**

The agent implements and tests the infrastructure changes locally. Production considerations, deployment and rollback,
end-to-end testing, and checking whether Lambda packages are the correct versions for deployment are outside the agent's
scope and are handed off to the developer. The agent need not inspect deployed artifacts or publish packages.

In `Infrastructure/modules/datapipeline/step_functions.tf`, map `$.ticket` to `ticket` in the Normalize Lambda payload. Preserve existing URI mappings, downstream state, resources, and notification safeguards. Merge must continue receiving `ticket` and its existing URI mappings.

Configure Merge’s `TICKET_TABLE_NAME` environment variable and grant its Lambda role `dynamodb:UpdateItem` on the ticket table. The compatible Merge implementation conditionally writes `FAILED_NO_VALID_INPUTS` to `job_status` on an existing ticket when no CSVs are found, then fails the execution. It permits the update from `STARTING_PIPELINE`, `PROCESSING`, or the same failure status; it must not create tickets or overwrite other terminal states. Configuration and update failures propagate.

These infrastructure changes depend on compatible application artifacts. The owner states that the application
behavior work is already done and the continuous-delivery process uses the latest trunk versions.
Story 3 in this repository is about AWS Batch on Fargate, not this application contract;
Stories 14 and 15 are not present in this repository. Do not change the ticket format or upload layout, or add legacy 
numeric-ticket compatibility.

**Repository findings and implementation constraints**

- `step_functions.tf` already maps Merge's ticket and URI fields and uses `ResultPath` to preserve the input; 
Normalize maps both URIs from `$.uploads` but omits `ticket`. Preserve the existing Classify and CalculatePII mappings 
and execution-data logging safeguard.
- `lambda.tf` currently gives Merge S3 and logging permissions, but no ticket-table environment variable or 
DynamoDB permission. `module.submit` exposes both ticket-table name and ARN.
- The root `module.submit` consumes bucket outputs from `module.datapipeline`. Passing Submit table outputs directly 
back as datapipeline module inputs can create a Terraform module dependency cycle. Resolve this without duplicating 
the table or bucket, for example by placing Merge's table-specific configuration in an appropriately separated component;
check the wiring with local mocked tests where possible. Preserve existing function and resource identities unless a
reviewed migration requires otherwise.
- Story 12's watcher and sweeper already receive `OUTPUT_BUCKET_NAME` in Terraform, but the compatible application 
artifact and its five-field output are assumed for this story. The current bucket-notification precondition
checks notification review and watcher permission; preserve it and do not treat it as proof of pipeline compatibility.

**Acceptance Criteria**

- Normalize’s payload maps `ticket` from `$.ticket` alongside its existing URI mappings. Merge retains its ticket and 
URI mappings, and subsequent tasks retain the fields they need.
- Focused tests confirm the configuration preserves the ticket and URI mappings for Normalize and Merge.
- Merge receives the correct ticket table name and has narrowly scoped `dynamodb:UpdateItem` permission for that table.
- Focused tests verify the mappings, environment configuration, and IAM scope. They fail if the Normalize ticket 
mapping is absent or points to the wrong field, or if existing mappings are disturbed.

**Developer handoff: deployment, rollback, and end-to-end verification**
The following are developer responsibilities, not agent acceptance criteria or tasks. The developer handles deployment,
rollback, package version checks, and end-to-end verification.

1. The developer will establish a controlled deployment window. Pause or safely drain new starts from both upload notifications and the 
scheduled sweeper; account for running executions and direct Lambda callers.
2. Deploy the compatible Normalize and Merge ZIPs and the infrastructure changes together while starts remain paused. 
Verify configuration, permissions, and state-machine mappings before resuming starts.
3. Resume starts and perform end-to-end verification using synthetic data. Keep prior Lambda artifacts and the prior state-machine definition available.
4. If rollback is needed, pause or drain starts and account for in-flight executions and direct callers again; 
roll back the artifacts and infrastructure together, verify compatibility, and then resume starts.

Suggested end-to-end checks include a valid PDF, invalid or empty PDFs, and mixed inputs; confirm the ticket and paths,
`FAILED_NO_VALID_INPUTS` status, status API response, and execution outcomes as appropriate. Check status-write failures
and conditional updates, including the `STARTING_PIPELINE` race. Use fresh ticket prefixes for initial checks: stale CSVs
can obscure a no-input result. A retry runs the pipeline again; check how existing CSVs affect it without deleting user data.

**Testing Guidance**

Write failing focused tests before changing infrastructure. Check state-machine mappings and preservation of downstream
fields, as well as Merge’s environment and least-privilege permission.

Use the existing mocked Terraform test pattern in `Infrastructure/modules/datapipeline/tests/retention.tftest.hcl` 
where applicable, plus root-level wiring checks. Run formatting, validation and targeted tests. If tests need new required
module inputs, update existing test fixtures and callers. Hand off any dependency-graph or deployment concerns discovered
during implementation to the developer rather than deploying or performing end-to-end checks.