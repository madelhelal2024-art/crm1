# CRM1 | Arabic-first CRM
Prototype implementing the initial PRD v1.0 vertical slice (13 Dec 2026).
Open public/index.html using a local HTTP server (python -m http.server 8000 --directory public).
No dependencies, no credentials, no external tracking. Demo records are synthetic; edits are in-memory and reset on reload. Never enter actual customer information.
## PRD coverage
- UX-01: responsive Arabic/English interface with RTL/LTR.
- CRM-01/02/03/04: demo contacts, leads, deals, stages and tasks.
- REP-01: computed metrics over demo records.
- AUTH-01: draft SQL foundation only, not a live integration.
- MSG-01, INT-01, AUTO-01, DATA-01, BILL-01, OPS-01: not implemented; tracked in docs/implementation.md.
## Supabase
database/foundation.sql is an unapplied schema draft. Provision an isolated development project only after owner approval of costs. Review and test authorization before migration. No service role keys in the browser or Git.
## Vercel
Static preview only; not a commercial release. The Vercel config serves public/ without a build.

## V0.2 pilot backend
New /pilot.html uses a same-origin Vercel API and caller JWT. No service-role key. Set SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY and CRM_PILOT_ENABLED=true only in an isolated development environment after all three SQL files and the negative authorization tests pass. Create verified test users in Supabase Auth manually. Pilot is disabled by default. Do not use real customer records until release gates pass. See docs/pilot.md.

## V0.3
Apply database/reporting.sql after the first two SQL files. Adds RLS-scoped sales reports, per-currency amounts, database-owned closing timestamps and immutable stage history. Still gated, not production.
