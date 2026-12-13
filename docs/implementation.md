# PRD implementation status
The original PRD stays the source of truth. This repository is public; only technical requirements and synthetic data are included.
| ID | Status | Remaining acceptance work |
|---|---|---|
| UX-01 | Prototype | Full translation, accessibility audit, real loading/error states |
| AUTH-01 | SQL draft only | Provision isolated Supabase project; auth, onboarding, invitations, MFA, RLS tests with two tenants |
| CRM-01 | Demo create/edit/search | Real persistence, phone normalization, deduplication, companies, history, permissions |
| CRM-02 | Demo create/edit | Source ingestion, dedup, qualification and conversion |
| CRM-03 | Demo create/edit/drag and keyboard select | Custom pipelines, history, currency, concurrency, close/reopen permissions |
| CRM-04 | Demo create/edit/complete | UTC, reminders, assignment, overdue processing |
| REP-01 | Demo computed KPIs | Real filters, scope, attribution, verified reports |
| ONB-01 | Pending | Company wizard, sector templates |
| MSG-01 / INT-01 | Pending | Official Meta integrations, consent, signature verification and idempotency |
| AUTO-01 | Pending | Durable queue, rule precedence, retry and event audit |
| DATA-01 | Pending | Import preview, mapping, safe export and permission tests |
| BILL-01 / OPS-01 | Pending | Subscription entitlements, payment integration and separate platform admin |
| CAL-01 / FLOW-01 / DOC-01 / API-01 / MKT-01 / AI-01 / AGENCY-01 | Later | Follow PRD priorities |
## Acceptance gates
1. Preview: verify Arabic/English, mobile, add/edit contacts, deals and tasks, move a card, require loss reason, compute won value, complete task, reset.
2. Development: migration on isolated project; negative tests for cross-tenant reads and writes, disabled membership, owner/agent scope, composite foreign keys; advisors and review.
3. Production: all P0 features, payment/Meta approvals, privacy review, recovery tests, zero known critical/high vulnerabilities. Never use demo as production.
## Security
No real data in preview. No client secrets. Schema deliberately grants authenticated owner/admin read-only until server-side authorization is implemented. No automatic deployment of database changes.
Official RLS guidance: https://supabase.com/docs/guides/database/postgres/row-level-security

## V0.2 additions
Pilot page and same-origin API, draft migration for bootstrap, membership-based RLS, versioning, metadata audit and one internal follow-up on manual lead insert. Disabled by default; database not provisioned and migration not executed. External providers and billing are still unimplemented. See pilot.md for acceptance gates.

## V0.3 additions
Reporting RPC with RLS, UTC period filters and per-currency won values; stage history; restricted insert columns and server-maintained close timestamps. Pilot has a reporting screen and stage-history dialog. No live database validation yet.
