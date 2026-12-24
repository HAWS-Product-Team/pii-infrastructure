# Story 12.5 — Pass the Ticket to PDF Normalization

## User Story

As a pipeline operator, I want the state machine to pass the ticket explicitly to `pdf2csv`, so that the upload flow and 
pipeline use the same ticket identity.

## Context and Scope

Submit creates an alphanumeric ticket and files are uploaded under `uploads/<ticket>/`. 
The watcher starts the state machine with `ticket`, `uploads`, `inputCsv`, `classifiedCsv`, and `piiReportJson`. 
The Normalize task invokes `pdf2csv` with the upload URI but not the ticket; Merge already receives both.

In `Infrastructure/modules/datapipeline/step_functions.tf`, pass `$.ticket` as `ticket` in the Normalize Lambda payload. 
Preserve the existing URI fields, downstream mappings, resources, and notification safeguards. 
Do not change the ticket format or upload layout. 
The application-side changes are specified in Story 15 and must be coordinated with this deployment.

## Acceptance Criteria

- The Normalize payload contains `ticket` mapped from `$.ticket`, alongside the existing input and output URI mappings. 
Merge continues to receive `ticket` and its existing URI mappings.
- A representative alphanumeric ticket and `uploads/<ticket>/` URI are passed unchanged to Normalize; 
the state machine retains the fields needed by subsequent tasks.
- Focused tests verify the state-machine mappings and fail if the ticket mapping is absent or points to the wrong field.
- After the compatible application ZIPs are deployed, review and apply the dev infrastructure plan. 
With synthetic data, verify the execution reaches both Normalize and Merge with the expected ticket and paths, 
then inspect the final execution status and artifacts. Record failures rather than assuming later stages are compatible.
- Document the deployment order and rollback considerations for the compatible Lambda artifacts and state machine. 
Do not apply production changes without a separately reviewed plan and authorization.

## Testing Guidance

Write a failing focused test before changing the state machine. Check that the added payload field does not disturb 
the existing execution input or downstream contract. A blank PDF is not a reliable success test; 
use a valid representative PDF for the end-to-end test and test invalid or empty input separately.