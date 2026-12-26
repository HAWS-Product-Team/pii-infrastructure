# Story 13 — Automatic Lambda Artifact Versioning

## Summary

As an operator, I want Terraform to detect the latest version of each Lambda ZIP in S3 automatically, so that I can 
deploy updated packages without tracking version IDs in `terraform.tfvars` or updating unchanged Lambda code.

## Current Situation

- The pipeline input bucket is also used for Lambda artifacts. Submit and check-ticket use it, as do the datapipeline 
Lambdas; the upload-watcher module uses one ZIP for its watcher, sweeper, and status functions.
- The watcher currently requires a manually supplied `upload_watcher_s3_object_version`. Other ZIP-based functions use 
bucket and key without an object version, so overwriting a ZIP at the same key does not itself tell Terraform to update 
their code.
- The input bucket also holds uploads and pipeline data, with existing lifecycle rules. It must remain separate from
  the new deployment artifact bucket; this story does not change its versioning or retention.

## Scope and Design

1. Inventory **all** Terraform-managed Lambda functions and their package types, artifact buckets, keys, and consumers 
before implementation. At minimum include submit, check-ticket, normalizer, merge, PII calculator, 
and all three upload-watcher handlers. Apply this story to every S3 ZIP-based Lambda discovered; document any 
image-based or externally managed functions and why they are excluded.
2. Create one Terraform-managed S3 bucket named `pii-lambdas-<environment>` exclusively for Lambda deployment
artifacts, in the same region as the functions, and enable its versioning. For dev the name is `pii-lambdas-dev`.
Block public access, enforce bucket-owner ownership, and use S3-managed server-side encryption (SSE-S3). Access is
available to account identities with the necessary AWS permissions; do not make the bucket public or create a separate
access-management system for this story. Document required permissions. Migrate every in-scope ZIP consumer and its publishing
workflow to this bucket, retaining configurable keys. Do not store uploads or pipeline data there. Preserve existing
buckets, objects, encryption, access controls, notifications, lifecycle rules, and unrelated infrastructure; do not
enable versioning on or remove artifacts from the input bucket as part of this story.
3. Use an `aws_s3_object` data lookup for the current object version of each distinct artifact key in the new bucket, 
and pass that real S3 version ID to each corresponding `aws_lambda_function.s3_object_version`. 
Resolve a shared ZIP once where practical and use the same result for all three watcher handlers. 
Organize the wiring to avoid module dependency cycles and keep adding a Lambda straightforward; retain configurable 
artifact keys and existing function names and settings.
4. Remove the mandatory manual watcher version input and its obsolete wiring, prompts, tests, and documentation. 
Give operators explicit migration instructions for removing any existing `upload_watcher_s3_object_version` assignment 
from their local configuration. Normal deployments must not require per-release version IDs in variables or manual 
version lookups.
5. Fail clearly if an artifact is missing, inaccessible, or has no usable version ID. S3 objects uploaded before 
versioning may have a `null` version; require republishing them after versioning is enabled rather than silently 
accepting an unversioned package. Provide a staged bootstrap procedure: the operator first creates and enables the
Terraform-managed bucket, waits for versioning to propagate, and copies the existing ZIPs into it at their configured
keys. The operator then runs and reviews a full Terraform plan and applies it. Document the concrete commands and any
targeted apply or import needed to bootstrap without creating a separate Terraform root. Explain the expected behavior
of a plan before artifacts exist. Avoid a dependency cycle or an impossible bootstrap.
6. Document artifact rollback retention and expected storage costs. The retention period is not yet approved: do not
choose an arbitrary expiration period or delete existing versions. Obtain an explicit decision before implementing
any automatic expiration of noncurrent artifact versions or delete markers; until then retain versions and document
the resulting storage costs and operational implications. Do not change input-bucket lifecycle rules.
7. Document the S3 permissions Terraform's execution identity and artifact publishers need, including version-specific
access where required. Use existing account IAM permissions; do not grant access to all account identities implicitly.
Keep secrets out of configuration and logs. Verify artifact bucket region and encryption compatibility with Lambda.

## Operator Workflow

1. Build and upload each changed ZIP to its configured key in the new environment-specific artifact bucket after versioning is enabled. 
Uploading the same bytes again creates a new S3 version and may cause a code update; this mechanism tracks object 
versions, not content hashes.
2. Run a fresh Terraform plan from `Infrastructure`, review the intended Lambda code changes and any other changes, 
then apply the reviewed plan. Uploading alone does not deploy. A saved plan pins the selected version; create 
a new plan to pick up a later upload.
3. To roll back, retain the previous known-good artifact and publish it as a new current version at the same key, 
then plan and apply. Document how to identify and recover that artifact, required permissions, retention limits, 
and how to verify the result. Do not require a permanent version override or manual `tfvars` edits for ordinary releases.
4. Update the operations manual with Lambda update instructions, bucket/key discovery, first-time setup, failure
troubleshooting, costs and retention, rollback, and the existing production upload check. Explain how Terraform detects
changes through S3 object version IDs, including shared ZIP consumers, and that versioning does not publish Lambda
function versions or aliases and does not automatically run Terraform.

## Acceptance Criteria

1. All in-scope ZIP-based Lambdas use the current actual S3 object version; the three watcher handlers use the same 
artifact version. No release requires manually entering a version ID, and removed configuration inputs 
have a documented migration.
2. The operator verifies in dev that, after a baseline apply, uploading one new ZIP makes a fresh plan show code updates only for its consumers; 
applying deploys that selected version. A subsequent unchanged plan shows no Lambda code update. 
Other configuration changes may still appear.
3. Operator verification confirms a new shared watcher ZIP updates watcher, sweeper, and status together; changing an unrelated ZIP does not update 
them. Verify the deployed code/version and a representative functional invocation, not just Terraform syntax.
4. Missing objects, missing permissions, disabled/suspended versioning, and legacy null-version objects 
produce actionable failures rather than silently deploying stale code. Document bootstrap and migration with existing
artifacts, including the first plan before artifacts exist, for the operator to exercise.
5. An older retained artifact can be republished and deployed through the documented rollback workflow. The new
bucket stores deployment artifacts only; existing bucket configuration and data are preserved, and plans do not
replace existing buckets or unrelated resources. Any artifact expiration is explicitly approved.
6. Tests cover each artifact mapping, shared-package behavior, version changes and failure paths. The coding agent runs
targeted tests and Terraform formatting and validation, and provides an operator verification checklist. The operator
performs AWS changes, artifact uploads, and dev plan and deployment verification; record results without exposing
credentials. Local implementation and documentation are complete with AWS verification explicitly pending the operator.
Production changes also require a separately reviewed plan and authorization.

## Implementation and Verification Guidance

- Write focused failing tests first, then implement the smallest maintainable wiring and update the tests as the
inventory evolves. Provide instructions for the operator to verify behavior in dev using non-sensitive test artifacts
and data where applicable.
- Check AWS provider behavior for `aws_s3_object.version_id`, unknown values during planning, and the selected 
AWS provider version. Do not let deferred data reads cause perpetual Lambda updates. Include operator verification that
applying a saved plan after a later upload deploys the version selected by that plan.
- Review first-enable propagation, existing state and bucket ownership. Document migration from the old bucket,
including copying all required ZIPs to the new bucket before switching consumers, verifying the deployment, and
leaving old objects in place for recovery. The operator will perform AWS changes and artifact uploads; a plan updating
all Lambdas during the dev migration is acceptable. Do not delete existing object versions or weaken existing retention
without approval. The operator should review the full plan before applying and clean up only test resources created for
this work.