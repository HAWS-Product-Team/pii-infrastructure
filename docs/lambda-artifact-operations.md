# Lambda artifact operations — Story 13

AWS deployment and verification are pending the operator. Terraform plans require
Python 3 and the AWS CLI as well as the AWS and external Terraform providers.
The CLI must use the same AWS account and credentials as Terraform: it independently
reads the actual bucket versioning state on every plan. A provider-only assumed role
is not inherited by the CLI; configure matching credentials for both. The check
currently invokes the CLI with `--region us-east-1`; verify that this matches the
deployment configuration before proceeding.

## Inventory and discovery

The destination is `${var.app_name}-lambdas-${var.environment}` (with the
default inputs: `pii-lambdas-dev`), in the functions' region, for deployment ZIPs
only. Check the effective local Terraform inputs and module configuration, not just defaults,
for the source bucket and keys. Current source is the pipeline input/uploads
bucket. Current default keys and consumers are:

| Key | Consumers |
| --- | --- |
| `lambdas/submit.zip` | submit |
| `lambdas/check-ticket.zip` | check-ticket |
| `lambdas/normalizer.zip` | normalizer |
| `lambdas/merge.zip` | merge |
| `lambdas/pii-calculator.zip` | PII calculator |
| `lambdas/upload-watcher.zip` | watcher, sweeper, status |

Keys are configurable; verify each actual key and ZIP's provenance, handler,
runtime and arm64 compatibility. These eight functions are all Terraform-managed
Lambda functions found in this repository; none uses an image package. Functions
managed outside this repository are not changed by this workflow.
Avoid storing credentials or sensitive data in plans, artifacts, output or logs.

From `Infrastructure`, inspect `variables.tf`, `main.tf` and the selected
workspace's input files, `TF_VAR_` environment values and automation/CLI
`-var` and `-var-file` overrides. Resolve `app_name`, `environment`,
`submit_lambda_s3_key`, `check_ticket_lambda_s3_key` and
`upload_watcher_s3_key` using the same inputs as the deployment; for example,
`terraform console` with the same `-var-file`/`-var` arguments can evaluate
`var.submit_lambda_s3_key` (and each other root variable). Likewise resolve
`normalizer_lambda_s3_key`, `merge_lambda_s3_key` and
`pii_calculator_lambda_s3_key` from the root inputs; the `datapipeline`
module call passes these through.
Check deployed Lambda configurations and trusted release records to identify the
actual source bucket and exact source keys; source and destination keys may differ.

## First-time bootstrap and migration

1. Select the intended AWS profile, account, region, Terraform workspace and
   backend; run `aws sts get-caller-identity` and inspect the configuration from
   `Infrastructure`. Coordinate changes and back up deployment metadata. A full
   plan before the bucket or ZIPs exist can fail on module-scoped S3 object
   lookups; it is not a bootstrap plan. Lookups must use a known bucket name and
   be scoped so these targets can plan without reading missing objects. If the
   targeted plan still reads them, stop and fix the implementation, not AWS state.
   A full plan before bootstrap can also fail at `data.external.artifact_versioning`:
   the AWS CLI cannot read versioning for a nonexistent bucket (or without
   access). This is not evidence that object keys are missing. Use the targeted
   bootstrap below; if the external check is still evaluated and fails, stop and
   resolve the implementation or credentials rather than bypassing the check.
2. The root addresses are:
   `aws_s3_bucket.lambda_artifacts`,
   `aws_s3_bucket_versioning.lambda_artifacts`,
   `aws_s3_bucket_public_access_block.lambda_artifacts`,
   `aws_s3_bucket_ownership_controls.lambda_artifacts`, and
   `aws_s3_bucket_server_side_encryption_configuration.lambda_artifacts`.
   From `Infrastructure`, after `terraform init` and selecting the correct
   workspace, create and review the targeted plan:

   ```bash
   terraform plan -out=artifact-bootstrap.tfplan \
     -target=aws_s3_bucket.lambda_artifacts \
     -target=aws_s3_bucket_versioning.lambda_artifacts \
     -target=aws_s3_bucket_public_access_block.lambda_artifacts \
     -target=aws_s3_bucket_ownership_controls.lambda_artifacts \
     -target=aws_s3_bucket_server_side_encryption_configuration.lambda_artifacts
   terraform show artifact-bootstrap.tfplan
   terraform apply artifact-bootstrap.tfplan
   ```

   Apply only after confirming the plan contains the intended bucket and security
   configuration, not unrelated changes. Targeting is bootstrap-only and includes
   dependencies; follow it with a full plan. Treat saved plans as sensitive.
   If the apply successfully created these resources, skip the imports below and
   continue to step 3.

   **Alternative: existing bucket.** If the globally unique name already exists,
   stop: verify account ownership, region, controls and state. Do not take over
   another account's bucket. If an authorized existing bucket is intended for
   management, coordinate state ownership and import the bucket and applicable
   configuration resources. From
   `Infrastructure`, after checking which resources already exist and are not
   already in this state, replace the example bucket name and run only the
   applicable imports (each uses the bucket name as its import ID):

   ```bash
   terraform import aws_s3_bucket.lambda_artifacts pii-lambdas-dev
   terraform import aws_s3_bucket_versioning.lambda_artifacts pii-lambdas-dev
   terraform import aws_s3_bucket_public_access_block.lambda_artifacts pii-lambdas-dev
   terraform import aws_s3_bucket_ownership_controls.lambda_artifacts pii-lambdas-dev
   terraform import aws_s3_bucket_server_side_encryption_configuration.lambda_artifacts pii-lambdas-dev
   ```

   Confirm import behavior against the installed AWS provider documentation and
   review plans before changes. Import may evaluate configuration and encounter
   the same external check; resolve any access/versioning issue rather than
   bypassing it. Never import a resource already managed in another state without
   a migration plan.
3. Confirm versioning is `Enabled`, public access blocked, ownership enforced and
   default encryption SSE-S3 (`AES256`), and bucket region matches Lambda. AWS
   recommends waiting 15 minutes after first enabling versioning before writes;
   wait, then verify before proceeding:

   ```bash
   aws s3api get-bucket-location --bucket pii-lambdas-dev
   aws s3api get-bucket-versioning --bucket pii-lambdas-dev
   aws s3api get-public-access-block --bucket pii-lambdas-dev
   aws s3api get-bucket-ownership-controls --bucket pii-lambdas-dev
   aws s3api get-bucket-encryption --bucket pii-lambdas-dev
   ```

   Substitute the correct bucket outside dev; S3 returns a null location for
   `us-east-1`. Check actual effective settings and region, not only the plan.
4. Copy each verified source ZIP to its configured destination key, including the
   shared watcher ZIP. Example, substitute actual source, destination and key (key in this case is just the filename):

   ```bash
   aws s3 cp s3://<input-bucket and source-key>/ s3://pii-lambdas-dev/ --sse AES256 --recursive
   aws s3api head-object --bucket pii-lambdas-dev --key <configured-key>
   ```

   Check every current object exists, has a real `VersionId` (not missing or
   `null`) and expected encryption. Republish after versioning is enabled if it
   has a null version. Verify content against the trusted build or known-good
   source; ETags are not universally content hashes. Leave source objects,
   input-bucket versioning, lifecycle and notifications unchanged.
5. Remove any local
   `upload_watcher_s3_object_version` assignment, including environment or
   automation-provided overrides. Preserve reviewed notification settings and
   existing deployment guards. Run `terraform plan -out=dev.tfplan`, inspect
   `terraform show dev.tfplan`, then apply `terraform apply dev.tfplan` only
   after review. Expect all migrated functions to update; reject replacement of
   existing buckets or unrelated changes. S3 notifications and the sweeper may
   start processing immediately. For production obtain separate authorization,
   review a separate plan, and follow the production upload check in the README.

## Publishing and rollback

Build and verify a release ZIP, then upload it to its configured key, for example
`aws s3 cp <release.zip> s3://pii-lambdas-dev/<configured-key> --sse AES256`.
Uploading creates a new S3 object version but does not deploy. A fresh Terraform
plan reads the current version ID and proposes code changes for its consumers;
apply the reviewed saved plan. A saved plan pins its selected version, even if a
later upload occurs; make a fresh plan to deploy that later version. Identical
bytes uploaded again can still trigger an update. S3 object versioning is not
Lambda published function versions or aliases, and does not run Terraform.

For rollback, identify the known-good version from protected release records and
`aws s3api list-object-versions --bucket pii-lambdas-dev --prefix <configured-key>`;
match the exact key, version and release, not merely the prefix. Retrieve it with
`aws s3api get-object --bucket pii-lambdas-dev --key <configured-key> --version-id <known-good-version-id> <local-zip>`,
verify its provenance and integrity, then upload it to the same key as a new
current version. Plan, review, apply and verify as for a release. Protect and
remove the local copy according to your security policy. A deleted or expired
version cannot be recovered this way; a delete marker can hide the current object.
Do not delete versions or add automatic expiration until retention is explicitly
approved. Retaining all noncurrent versions accumulates S3 storage charges; also
budget for requests, transfers and any applicable logging. Monitor storage and
agree a recovery window and cost before adopting a lifecycle policy.

## Permissions and failures

Use existing least-privilege account IAM: Terraform's execution identity needs
bucket creation/configuration and state access, `s3:GetBucketVersioning`,
`s3:GetObject` for current object lookups and `s3:GetObjectVersion` for versioned
reads where required, plus the Lambda and other permissions needed by the plan.
Publishers need `s3:PutObject` on artifact keys and bucket/region inspection;
copying needs source `s3:GetObject` (or `s3:GetObjectVersion` for a source
version). Rollback additionally needs `s3:ListBucketVersions` and
`s3:GetObjectVersion` plus destination `s3:PutObject`. Bucket policies, SCPs and
any source KMS key policies must also permit the operation; SSE-S3 does not
require a customer KMS key. Do not grant blanket account access or put secrets in
variables, saved plans or logs.

On missing key or access denied, verify profile, account, region, exact key,
permissions and bucket policies; distinguish an absent object from a denied
lookup. On suspended/disabled versioning or null version, restore enabled
versioning, wait for propagation as appropriate and republish. If a data lookup
is deferred or a plan repeatedly changes Lambda without an upload, stop and
investigate the implementation and provider behavior. For an incompatible ZIP,
wrong region or encryption failure, correct the artifact or configuration, then
create a fresh plan. Never bypass these failures by pinning a stale version.

## Dev verification checklist

- Record account, region, implementation revision, workspace, bucket controls,
  effective keys and baseline deployed code identifiers without secrets.
- After baseline apply, upload one non-sensitive ZIP. A fresh plan should update
  only its consumers' Lambda code; review unrelated configuration separately.
  Apply and confirm deployed Lambda code (for example `aws lambda get-function`
  and its `CodeSha256` against the verified build), then invoke a representative
  function and inspect results and logs safely. An unchanged fresh plan must show
  no Lambda code update.
- Repeat with the watcher ZIP: watcher, sweeper and status should change together;
  an unrelated ZIP must not update them. Verify the shared code and functional
  behavior without bypassing the existing notification/contract guards.
- Create a saved plan after upload A, upload B, and apply the reviewed saved plan:
  confirm A deployed; a new plan should select B. Exercise rollback to a retained
  known-good version and confirm the resulting code and functional invocation.
- Exercise missing, inaccessible and null-version cases in dev without exposing
  data; confirm actionable failure. Also confirm suspended versioning fails.
  Record outcomes and outstanding issues.
  Complete an end-to-end non-sensitive upload when the existing guards permit it;
  inspect execution input, ticket status, outputs and logs. Production requires
  separate review and authorization.