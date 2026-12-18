# Story 4 — API Gateway HATEOAS flow

This document updates the original mock API story to reflect the current infrastructure configuration. PII means personal inflation index. The frontend is outside the scope of this infrastructure repository; this is a handoff for its development, not proof of what is deployed.

## Sources and scope

- [API Gateway routes, integrations, authorization and CORS](../Infrastructure/modules/api-gateway/main.tf)
- [Current welcome and report mocks](../Infrastructure/modules/api-gateway/mocks.tf)
- [API Gateway outputs](../Infrastructure/modules/api-gateway/outputs.tf)
- [Submit and direct upload design](Story%2010%20Ticket%20number.md)
- [Ticket authentication design](Story%2011%20Check%20Ticket.md)
- [Input bucket CORS](../Infrastructure/modules/datapipeline/s3.tf)

Terraform configures the API stage using the environment name and exposes its base URL as the module output `stage_invoke_url`. The welcome endpoint is the stage root, not `/api/v1/welcome`. Deployment state and the behavior of Lambda packages maintained outside this repository must be verified separately.

## Routes

Paths below are relative to the configured stage base URL.

| Method and path | Authorization | Integration |
| --- | --- | --- |
| `GET /` | None | Welcome mock |
| `POST /spending-history` | None | Submit Lambda proxy |
| `GET /pii-report-status` | Ticket authorizer | Status Lambda proxy |
| `GET /pii-report` | Ticket authorizer | Report mock |

The welcome and report mocks return links containing `rel` and `href`; they do not include `method`, `type`, or `title`. Clients should discover subsequent actions by relation rather than hard-coding paths, but must know the HTTP method for each supported action. Treat links as untrusted: validate their destinations before sending credentials. The configured mock links start with `/` but are intended as API resource paths; resolve them against the configured stage base without dropping the stage, and do not send credentials to other origins.

## Welcome: `GET /`

The configured mock returns HTTP 200 with this JSON body:

```json
{
  "messages": [
    "Official inflation rates don't reflect your life. Build a personal inflation index based on what you actually buy, and see how prices really affect you."
  ],
  "links": [
    {"rel": "upload", "href": "/spending-history"},
    {"rel": "upload-status", "href": "/pii-report-status"}
  ]
}
```

Display the messages as text and offer the upload action. The status link can also be used by a returning user who has retained valid ticket credentials.

## Upload spending history: `POST /spending-history`

The endpoint is an unauthenticated Lambda proxy, not a mock multipart upload. The [submit design](Story%2010%20Ticket%20number.md#background--architecture-overview) describes a JSON manifest with a `files` array; it expects a ticket and secret plus presigned URLs for direct PDF uploads to S3. Its acceptance criteria describe response fields `ticketId`, `secret`, `uploadPrefix`, and `uploads`, but the exact manifest and response schemas must be confirmed against the actual Lambda or deployed API.

Allow selection and review of PDFs, submit the manifest using the `upload` link, and upload each file to its corresponding presigned URL with `PUT` and `Content-Type: application/pdf`. Show per-file progress and errors; do not treat the upload as complete if any file fails. Handle expired URLs and network errors without exposing them. Agree on a recovery strategy for the secret, which the submit design says is returned only once.

## Report status: `GET /pii-report-status`

This route uses a status Lambda proxy, not the original completed-status mock. Both status and report routes use the `TicketAuth` TOKEN authorizer. The [ticket design](Story%2011%20Check%20Ticket.md#authorization-header-contract) specifies:

```http
Authorization: Ticket <ticket_id>:<secret>
```

Show the status and any progress returned by the backend. Poll while processing, stop on completion or terminal failure, and offer recovery for transient errors. Follow a returned report link when available. Confirm status values, response and link schemas, polling interval, and expiration behavior against the Lambda or deployed API; this infrastructure does not define them. Gateway responses configure JSON messages `Unauthorized` for HTTP 401 and `Access Denied` for HTTP 403.

## Report: `GET /pii-report`

With ticket authorization, the configured mock returns HTTP 200 with this JSON body:

```json
{
  "message": "Your personal inflation is 14.",
  "links": [
    {"rel": "self", "href": "/pii-report"}
  ]
}
```

Display the response and offer print/save, but clearly identify this as mock data, not a real calculation. The mock does not provide the old `personalInflation` or `nationalCPI` fields.

## Frontend safety and integration

- Render server messages as text, not HTML; provide accessible labels, keyboard navigation, loading states, and clear recovery actions.
- Keep ticket secrets and presigned URLs out of logs, analytics, and browser URLs. Send ticket credentials only to validated API destinations, never to S3 upload URLs.
- Handle missing links, failed or expired uploads, network errors, unauthorized or expired tickets, and unexpected responses without exposing sensitive details.
- The welcome mock sets `Access-Control-Allow-Origin: *`. The status route configures an `OPTIONS` response for the configured frontend origin and `Content-Type,Authorization`; Gateway error responses also configure CORS. The input bucket configures CORS for `PUT`. These settings do not establish end-to-end browser CORS for every route or Lambda response; verify preflight, success, and error responses in the target deployment.
- Confirm upload limits, privacy and retention wording, credential recovery, and retry behavior before presenting them as guarantees.

## Acceptance checks for the frontend handoff

- The client starts at the configured stage root and discovers the upload and status actions by relation.
- A user can submit a supported manifest, upload PDFs directly, view status, and follow an available report link; failures and missing links are handled.
- Credentials are only sent to trusted API destinations, and mock report data is clearly identified.
- Mocked frontend tests cover navigation, upload failures, status polling, authorization failures, missing links, and credential protection. Confirm the full flow and CORS against the deployed API once the Lambda contracts are available.