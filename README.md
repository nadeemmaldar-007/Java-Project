# Acme MWO – Maintenance Work Orders

A full-stack web application for Acme Rockets' maintenance work orders: requesters raise work, technicians do it, supervisors review it, and the plant manager watches what is overdue or urgent and can step in.

| Layer | Technology |
|-------|------------|
| Frontend | Angular 22 (standalone components, signals, reactive forms), TypeScript |
| Backend | .NET 11, ASP.NET Core controllers, EF Core 11, JWT, Swagger/OpenAPI, health checks |
| Database | SQL Server (inspect and query it in SQL Server Management Studio 22) |
| Tests | xUnit + ASP.NET Core integration tests (backend), Vitest + jsdom (frontend), coverlet and V8 for coverage |
| Tooling | Node.js 26 for the Angular build |

Everything is served from one address: the API serves the built Angular app, so there is no cross-origin set-up to maintain.

**Contents:** [1 What it does](#1-what-it-does) · [2 Repository layout](#2-repository-layout) · [3 Prerequisites](#3-prerequisites) · [4 Quick start](#4-quick-start) · [5 Demo accounts](#5-demo-accounts) · [6 Configuration](#6-configuration) · [7 Roles and permissions](#7-roles-and-permissions) · [8 E-mail notifications](#8-e-mail-notifications) · [9 Tests and code coverage](#9-tests-and-code-coverage) · [10 Security notes](#10-security-notes) · [11 Known limits](#11-known-limits-of-this-build)

---

## 1. What it does

**Sign in.** The login page asks for a user name, a password and the portal to enter (Requester, Technician, Supervisor or Plant manager). The API returns a JWT that carries only the portal role you chose; it is stored in an `HttpOnly`, `SameSite=Strict` cookie, so page scripts never see it.

**Four role-based dashboards.** Each role has its own dashboard and its own routes. Opening another role's dashboard shows a 403 page, and the API enforces the same rule on every endpoint.

| Role | Dashboard | Can do |
|------|-----------|--------|
| Requester | My requests: status counts, overdue, drafts, recent activity | Create and edit drafts, upload attachments, **remove own attachments while the request is still a Draft**, open (submit) the request, soft-delete own drafts |
| Technician | My assigned work: today's queue, overdue, on hold | Start, hold, resume, send for review, record the work, **view and download the attachments** of assigned work |
| Supervisor | Review queue, escalated work, team workload | Review, complete or send back, cancel, reassign the technician, **soft-delete any submitted work order** (with a reason), view and download attachments, read their deleted work orders. On work the plant manager escalated to them: complete it directly, reassign the technician or cancel it |
| Plant manager | Watch-list: overdue work and High/Emergency work in progress | Open the full work order (details, history, attachments), **view and download attachments**, **reassign it to a supervisor**, **complete it** or **cancel it** |

**Data isolation.** A requester sees only work they raised; technicians and supervisors see work assigned to them (never someone else's drafts); the plant manager sees only the watch-list (live work that is overdue or High/Emergency priority).

### Plant manager and escalation

The plant manager's watch-list is *live work that is overdue or has High or Emergency priority* (Draft, Completed, Cancelled and deleted work are never on it). From a watch-list work order the plant manager can:

1. **Reassign to a supervisor** (`POST /api/work-orders/{id}/reassign-supervisor`). The work order is marked *escalated* (who and when are stored), the history gets an `Escalated` row, and the new supervisor, the previous supervisor and the technician are e-mailed.
2. **Complete** it (workflow step T9, needs completion notes) or **cancel** it (T10, needs a comment).

Once a work order is escalated to a supervisor, that supervisor can **complete it directly** (T11, no need to wait for the technician's review), **reassign it to a technician**, or **cancel it** (T8). The Supervisor dashboard has a "Reassigned to me" card and list for these.

### Soft delete and history

Nothing is ever physically deleted. Work orders (`IsDeleted`, `DeletedAt`, `DeletedById`, `DeleteReason`) and attachments (`DeletedAt`, `DeletedById`) are only marked as deleted: every list and detail query leaves marked rows out, and the data layer refuses any physical delete (users are deactivated with `IsActive`, never removed).

* A **supervisor** may delete the work orders assigned to them in **any submitted status** (Open to Cancelled) by giving a reason. The row stays in the `WorkOrders` table with who, when and why; its attachments and its entire history stay too. The requester and technician are e-mailed.
* A supervisor can still **read** their deleted work orders (Supervisor dashboard → "Deleted" card, or `GET /api/work-orders?deleted=true`), read-only. A deleted work order offers no actions to anybody.
* A **requester** may soft-delete only their own Draft.
* Every change to a work order writes an **append-only history row** (who, when, what changed, from → to), including `SoftDeleted`, `Escalated`, `AttachmentAdded` and `AttachmentRemoved`. The application refuses to edit or remove history and a SQL Server `INSTEAD OF` trigger (`database/03-history-append-only-trigger.sql`) enforces the same inside the database.

### Attachments

| Action | Requester | Technician | Supervisor | Plant manager |
|--------|:---------:|:----------:|:----------:|:-------------:|
| Upload (own work order, until Completed/Cancelled) | yes | no | no | no |
| Remove | own file, **only while the work order is a Draft** | no | no | no |
| List names and sizes | own work order | assigned work | assigned work | watch-list |
| **View / download** | no | **yes** (assigned work) | **yes** (assigned work) | **yes** (watch-list) |

* Maximum **3 MB per file** (3,145,728 bytes is accepted, one byte more is rejected with `413`), up to 20 files per work order.
* Allowed types: JPG, JPEG, PNG, HEIC, PDF, DOCX, XLSX, PPTX, TXT, CSV. Content is checked by file signature, not by the name you gave it, and scanned for malware. A file can be viewed or downloaded only after the scan came back clean.
* Removing an attachment is a soft delete: the file and the history row stay for audit.
* PDFs, PNG/JPEG images and text open in the browser (**View**, sandboxed and `nosniff`); everything else downloads (**Download**).
* Attachment content never appears on any dashboard.

### E-mail notifications

Every business event queues full-detail e-mails (number, title, description, priority, plant, line, asset, people, due date, status, link, comment) through a transactional outbox: the e-mail row is saved in the same database transaction as the change, a background worker sends it with retry and back-off, and a dedup key prevents duplicates. Requesters, supervisors and technicians receive the work order's clean attachments (not for a deleted work order); the rule is applied again at send time. Who gets which event is listed in [section 8](#8-e-mail-notifications), together with how to switch to a real SMTP server.

### Validation and errors

Every request is validated on the server (lengths, required fields per workflow step, due date not in the past, allowed values, file rules) and the same limits are applied in the Angular forms. Errors come back as RFC 7807 problem details with a field-by-field list.

| Situation | Response |
|-----------|----------|
| Missing user name or password | `400` with field errors |
| Unknown user or wrong password | `401` "Incorrect user name or password" (same message for both) |
| 5 failed attempts in 15 minutes | `429` with `Retry-After` |
| Right password, **role not held** (e.g. a requester choosing Supervisor) | `403` |
| Calling an endpoint your role may not use | `403` |
| Someone else's work order, or one outside the plant manager's watch-list | `404` (existence is not revealed) |
| Stale `rowVersion` (someone else edited it first) | `409` |
| Action not allowed in the current status (for example removing an attachment after submit) | `409` |
| Attachment over 3 MB | `413` |
| File type not allowed, empty file, or content that does not match its extension | `400` |
| Upload sent as anything other than a multipart form | `415` |

### API overview

| Method and URL | Who | Purpose |
|----------------|-----|---------|
| `POST /api/auth/login`, `/logout`, `/token`; `GET /api/auth/me` | everyone | Sign in (cookie) or get a bearer token; current user |
| `GET /api/dashboards/{requester\|technician\|supervisor\|plant-manager}` | the matching role | Dashboard data. `plant-manager/items` pages the watch-list |
| `GET /api/work-orders` (`?deleted=true` for supervisors) | participants | Role-scoped list with filters, sorting and paging |
| `GET /api/work-orders/{id}` | participants | Detail with allowed actions, attachments and history |
| `POST /api/work-orders`, `PUT /api/work-orders/{id}` | requester | Create, edit a Draft |
| `PUT /api/work-orders/{id}/work` | technician | Record the work performed and downtime |
| `POST /api/work-orders/{id}/transitions` | per workflow table | Move to another status (T1 to T11) |
| `POST /api/work-orders/{id}/reassign` | supervisor | Change the technician |
| `POST /api/work-orders/{id}/reassign-supervisor` | plant manager | Escalate to a supervisor |
| `DELETE /api/work-orders/{id}?reason=` | requester (Draft), supervisor | Soft delete |
| `GET/POST /api/work-orders/{id}/attachments` | list: participants, upload: requester | Attachment list and upload |
| `GET /api/work-orders/{id}/attachments/{aid}/content?inline=` | technician, supervisor, plant manager | View or download |
| `DELETE /api/work-orders/{id}/attachments/{aid}` | requester (Draft only) | Remove an attachment |
| `GET /api/users/lookup`, `GET /api/meta` | by role / everyone | People for assignment, reference data |

### Health checks (one per API area)

| URL | Area |
|-----|------|
| `/api/auth/health` | Authentication |
| `/api/users/health` | User lookup |
| `/api/work-orders/health` | Work orders (database, outbox, e-mail) |
| `/api/attachments/health` | Attachments (database, file store, malware scanner) |
| `/api/dashboards/health` | Dashboards |
| `/api/meta/health` | Reference data |
| `/health/live`, `/health/ready` | Process liveness; database readiness |

### Swagger

Open `/swagger` (enabled in Development; set `Swagger:Enabled=true` to turn it on elsewhere). The dropdown has "All APIs" plus one group per area: auth, work-orders, attachments, dashboards and reference (users and meta). The page itself needs no sign-in; the API calls do: run `POST /api/auth/login` once in Swagger (body `{"username":"requester-1","password":"...","role":"Mwo.Requester"}`) and the session cookie is used for every later call. Every endpoint lists its roles, request and response shapes, and the error responses above.

---

## 2. Repository layout

```
Mwo.sln
src/
  Mwo.Domain/          entities, enums, the workflow table, permissions, notification rules (no dependencies)
  Mwo.Application/     DTOs, service contracts, validation, options, e-mail composer
  Mwo.Infrastructure/  EF Core, services, e-mail outbox, attachment store, background jobs, seed import
  Mwo.Api/             controllers, JWT, Swagger, health checks, CLI verbs, wwwroot (built Angular app)
frontend/              Angular 22 app (Vitest unit tests sit next to the code as *.spec.ts)
database/              SQL scripts for SSMS (create DB, least-privilege login, history trigger, inspection queries) + seed CSV
scripts/               setup, update-database and coverage scripts (.ps1 for Windows, .sh for macOS/Linux)
coverlet.runsettings   what the backend coverage run measures and leaves out
.editorconfig          indentation and file-ending rules (formatting only)
tests/
  Mwo.Domain.Tests/    xUnit tests of the business rules (workflow, permissions, notifications, validation)
  Mwo.Api.Tests/       xUnit integration tests of the whole API: real controllers, services, database and mail files
  api-smoke/           black-box HTTP checks against a running app (Python, about 375 checks)
  ui-e2e/              browser checks against a running app (Playwright, about 145 checks)
docs/decisions/        why things are the way they are (including where this build departs from the pack)
```

---

## 3. Prerequisites

- .NET SDK 11
- Node.js 26 and npm 10
- SQL Server 2019 or later (LocalDB, Express, Developer, or a container) and **SQL Server Management Studio 22** to look at the data
- Optional: Python 3.11+ for the smoke and browser tests

## 4. Quick start

Windows (PowerShell 7):

```powershell
./scripts/setup.ps1                      # asks for the demo-account password
dotnet run --project src/Mwo.Api
```

macOS / Linux:

```bash
MWO_CONNECTION="Server=localhost,1433;Database=MwoDb;User Id=sa;Password=...;TrustServerCertificate=True;Encrypt=True" \
./scripts/setup.sh
dotnet run --project src/Mwo.Api
```

Open **https://localhost:7243** (run `dotnet dev-certs https --trust` once if the browser complains about the certificate).

The script stores the JWT signing key and connection string in .NET user-secrets (never in a committed file), creates the first EF Core migration (`InitialCreate`) if the repository does not have one, creates the database and tables, creates the demo accounts, imports the 20 seed work orders from `database/seed/mwo-seed.csv`, and builds the Angular app into `src/Mwo.Api/wwwroot`. It is safe to run again.

### Upgrading an existing database (needed once for this version)

This version added columns for escalation (`EscalatedAt`, `EscalatedById`) and soft-delete details. EF Core needs a migration for them, and the app deliberately never changes the schema by itself on start-up. Stop the running app, then run **one** command:

```powershell
./scripts/update-database.ps1          # macOS / Linux: ./scripts/update-database.sh
```

It asks EF Core whether the model differs from the last migration, generates one delta migration if so (existing migrations and data are untouched), and applies all pending migrations. Running it again changes nothing. If you start the app before running it, requests that touch the new columns fail and `/health/ready` reports "The database is not ready. Has the migration been applied?"; the `migrate` and `init` verbs stop with "run ./scripts/update-database". Both mean the same thing: run the script.

### The same thing by hand

```bash
dotnet tool restore

# secrets
dotnet user-secrets set "Jwt:Key" "<64+ random characters>" --project src/Mwo.Api
dotnet user-secrets set "ConnectionStrings:Mwo" "<your connection string>" --project src/Mwo.Api

# create or update the migration, then apply it
./scripts/update-database.sh            # or: dotnet ef migrations add <Name> ... ; dotnet run --project src/Mwo.Api -- migrate

# demo accounts + seed data
dotnet run --project src/Mwo.Api -- init --password "<12+ character demo password>"
# The password can also come from the MWO_DEMO_PASSWORD environment variable; with neither, a random one is
# generated and printed once. Step by step: migrate, provision-users, seed [--file path.csv], run-reminders.
# Demo accounts are never created when ASPNETCORE_ENVIRONMENT=Production.

# frontend
cd frontend && npm ci && npm run build      # output goes to src/Mwo.Api/wwwroot
cd .. && dotnet run --project src/Mwo.Api
```

Command-line verbs of the API project (`dotnet run --project src/Mwo.Api -- <verb>`): `migrate`, `provision-users`, `seed`, `run-reminders`, `send-test-email --to you@example.com`, `outbox-status`, `init`, `help`.

Nothing changes the database when the web app starts; only the verbs above do. In SSMS you can also run `database/01-create-database.sql` first and `database/04-ssms-inspection-queries.sql` afterwards to look at work orders, soft-deleted work orders, escalations, history and the outbox. `database/02-runtime-login-least-privilege.sql` creates a SQL login for the web app that can read and write data but cannot alter the schema.

### Developing the frontend with live reload

```bash
dotnet run --project src/Mwo.Api         # API on https://localhost:7243 / http://localhost:5243
cd frontend && npm start                 # http://localhost:4200, proxies /api to the API (proxy.conf.json)
```

## 5. Demo accounts

All demo accounts use the password you chose in setup. They exist only in your own database. You can sign in with the full e-mail address or the part before the `@` (for example `requester-1`).

| User name | Roles held | Try it |
|-----------|-----------|--------|
| `requester-1@acme.test` | Requester | Raise a request, attach a file under 3 MB, remove it again while still a Draft |
| `requester-2@acme.test` | Requester | Sees none of requester-1's work |
| `technician-1@acme.test` | Technician | Start / hold / send for review; view and download the requester's attachments |
| `technician-2@acme.test` | Technician | Separate queue |
| `supervisor-1@acme.test` | Supervisor | Review, soft-delete, view attachments, handle escalated work |
| `supervisor-2@acme.test` | Supervisor | Separate team; a good target for "reassign to supervisor" |
| `plantmanager-1@acme.test` | Plant manager | Watch-list, attachments, reassign to a supervisor, complete, cancel |
| `multirole-1@acme.test` | Requester + Technician | Picks the portal at login; the token holds only that role |

Quick checks of the rules:

* Sign in as `requester-1` and choose **Supervisor** → 403. Enter a wrong password → 401.
* As a requester, attach a 3 MB file → accepted; 3 MB + 1 byte → rejected. Remove it while the request is a Draft → works; open the request, and the remove button is gone.
* As the assigned technician or supervisor, open a work order → attachments have **View** and **Download**.
* As the plant manager, open an overdue or High-priority work order → **Reassign to supervisor**, **Complete** and **Cancel** are offered. Reassign it to `supervisor-2`, sign in as that supervisor, and the work order is in "Reassigned to me" with Complete, Reassign technician and Cancel.
* As a supervisor, delete a work order with a reason. It disappears from the live list, shows under Deleted (read-only), and in SSMS query 3 still shows the row.

In development the login page also shows one-click buttons that fill in the user name and role; they are not included in a production build.

## 6. Configuration

Everything below can be set in `appsettings*.json`, user-secrets or environment variables (`Section__Key`).

| Key | Default | Meaning |
|-----|---------|---------|
| `ConnectionStrings:Mwo` | local SQL Server (Windows auth) | Database. Keep real values in user-secrets |
| `Jwt:Key` | none, **required** | At least 32 bytes (64+ random characters recommended); the app refuses to start without it |
| `Jwt:Issuer`, `Jwt:Audience` | `acme-mwo`, `acme-mwo-clients` | Token claims |
| `Jwt:ExpiryMinutes`, `Jwt:CookieName` | `60`, `mwo_session` | Session length and cookie name |
| `Plant:Name`, `Plant:TimeZoneId` | Plant 1, `Asia/Kolkata` | "Today" and "overdue" are calculated in this time zone |
| `Attachments:RootPath` | `App_Data/attachments` | Where files are stored (outside `wwwroot`, never served directly) |
| `Scanner:Provider` | `BuiltIn` | `BuiltIn` (signature + EICAR test) or `ClamAv` with `ClamAvHost`/`ClamAvPort` |
| `Email:Provider` | `PickupDirectory` | `PickupDirectory` writes `.eml` files; `Smtp` sends through a real server |
| `Email:SmtpHost`, `SmtpPort`, `SmtpUseSsl` | `localhost`, `2525`, `false` | SMTP server |
| `Email:SmtpUsername`, `Email:SmtpPassword` | empty | SMTP credentials. **Keep them in user-secrets**, never in a committed file |
| `Email:From`, `Email:PickupDirectory` | `mwo@acme.test`, `App_Data/mail-outbox` | Sender and development drop folder |
| `Notifications:IncludeFullDetails` | `true` | Full-detail e-mails |
| `Notifications:IncludeAttachments` | `true` | Attach files for allowed roles |
| `Notifications:MaxAttachmentBytesPerEmail` | 20 MB | Total attachment size per e-mail |
| `Notifications:RedirectTo` | empty | Send every mail to one address (safe testing). **Required** when `Email:Provider=Smtp` outside Production |
| `Notifications:BaseUrl` | `https://localhost:7243` | Link target in e-mails |
| `Notifications:PollSeconds`, `MaxAttempts` | `15`, `6` | Outbox worker |
| `Reminders:Enabled`, `RunAtLocalTime`, `DueSoonDays` | `true`, `07:00`, `3` | Daily due-soon / overdue reminders |
| `Swagger:Enabled` | on in Development | Swagger UI at `/swagger` |
| `RateLimiting:LoginPerMinute` | `20` | Per-IP limit on the login endpoint |
| `BackgroundJobs:Enabled` | `true` | Outbox worker and reminders |

The 3 MB limit is a constant in the domain (`AttachmentRules`), so the API, the Angular form and the tests all use the same number.

## 7. Roles and permissions

| Capability | Requester | Technician | Supervisor | Plant manager |
|-----------|:--------:|:----------:|:----------:|:------------:|
| Own dashboard | yes | yes | yes | yes |
| Create / edit draft work order | own | no | no | no |
| See work order list and details | own | assigned, not Draft | assigned, not Draft | watch-list (overdue or High/Emergency, live) |
| Workflow: open (T1) | own | no | no | no |
| Workflow: start, hold, resume, send for review (T2 to T5) | no | assigned | no | no |
| Workflow: complete, send back (T6, T7) | no | no | assigned | no |
| Workflow: cancel (T8) | no | no | assigned | no |
| Workflow: complete (T9) / cancel (T10) | no | no | no | **watch-list** |
| Workflow: complete directly (T11) | no | no | **escalated to them** | no |
| Change the technician | no | no | assigned (any live submitted status) | no |
| Reassign to a supervisor (escalate) | no | no | no | **watch-list** |
| Soft delete (reason required) | own Draft | no | **assigned, any submitted status** | no |
| Read soft-deleted work orders | no | no | their own, read-only | no |
| Upload attachment | own work order | no | no | no |
| Remove attachment | own, **Draft only** | no | no | no |
| List attachment names | own | assigned | assigned | watch-list |
| **View / download attachment** | no | **assigned** | **assigned** | **watch-list** |
| See history | own | assigned | assigned (and their deleted ones) | watch-list |
| Look up people for assignment | technicians and supervisors | no | technicians only | supervisors only |

Workflow steps: **T1** Open work order · **T2** Start work · **T3** Put on hold · **T4** Resume work · **T5** Send for review · **T6** Complete · **T7** Send back · **T8** Cancel · **T9** Plant manager completes · **T10** Plant manager cancels · **T11** Escalated supervisor completes. Each step states which fields it requires. The same table drives the server rules and the buttons the UI offers, so they cannot disagree.

## 8. E-mail notifications

| Event | Triggered by | Who is e-mailed |
|-------|--------------|-----------------|
| Opened | Requester submits (T1) | Technician, supervisor |
| Reassigned | Supervisor changes the technician | The **new** technician |
| Sent for review | Technician (T5) | Supervisor |
| Sent back | Supervisor (T7) | Technician |
| Completed | Supervisor (T6, T11) or plant manager (T9) | Requester, technician. Also the assigned supervisor when the plant manager completed it, and the plant manager who escalated it when someone else completed it |
| Cancelled | Supervisor (T8) or plant manager (T10) | Same as Completed |
| Escalated | Plant manager reassigns to a supervisor | New supervisor, technician, and the previous supervisor (told they no longer own it) |
| Deleted | Supervisor soft-deletes | Requester, technician, and the escalating plant manager if there was one |
| Due soon | Daily job, work due within `Reminders:DueSoonDays` | Technician (once) |
| Overdue | Daily job | Technician every day; also the supervisor for High and Emergency work |

* One message per person per event, even if they hold two roles on the work order.
* Attachments are included for the **requester, supervisor and technician** and only when the scan is clean and the total is under `Notifications:MaxAttachmentBytesPerEmail`. Plant managers and a supervisor who just lost a work order open files in the application instead. The rule is checked again when the mail is sent, so a role change in between cannot leak a file.
* The mail is queued in the same transaction as the change; a failed send is retried with back-off up to `Notifications:MaxAttempts` times.

**Development (default).** `Email:Provider=PickupDirectory` writes each message as an `.eml` file to `src/Mwo.Api/App_Data/mail-outbox` (open it with any mail client). Nothing leaves the machine.

**Real SMTP.**

```bash
dotnet user-secrets set "Email:Provider" "Smtp" --project src/Mwo.Api
dotnet user-secrets set "Email:SmtpHost" "smtp.example.com" --project src/Mwo.Api
dotnet user-secrets set "Email:SmtpPort" "587" --project src/Mwo.Api
dotnet user-secrets set "Email:SmtpUseSsl" "true" --project src/Mwo.Api
dotnet user-secrets set "Email:SmtpUsername" "<user>" --project src/Mwo.Api
dotnet user-secrets set "Email:SmtpPassword" "<password>" --project src/Mwo.Api
dotnet user-secrets set "Notifications:RedirectTo" "you@example.com" --project src/Mwo.Api   # safe testing: every mail goes here
dotnet run --project src/Mwo.Api -- send-test-email --to you@example.com                      # proves the settings
dotnet run --project src/Mwo.Api -- outbox-status                                             # queued / sent / failing counts
```

Outside Production, SMTP refuses to send unless `Notifications:RedirectTo` is set, so a test environment can never mail real people by accident. Clear it in Production.

## 9. Tests and code coverage

| Suite | What it covers | Tests |
|-------|----------------|------:|
| `tests/Mwo.Domain.Tests` (xUnit) | Workflow table T1 to T11, permissions per role, plant-manager scope, soft delete, escalation, notification recipients, validation, seed parsing | 111 |
| `tests/Mwo.Api.Tests` (xUnit + `WebApplicationFactory`) | Every endpoint through the real pipeline with a real database and mail files: sign-in and errors, role access (401/403/404), pipeline (CSRF, headers), work order CRUD and workflow, technician/supervisor/plant-manager attachments, requester removal rules, supervisor soft delete and history, plant manager actions and escalation, dashboards, e-mail content and attachments, reminders, CLI verbs, file store and malware scanner | 143 |
| `frontend` (Vitest + jsdom) | Services, interceptors, guards, role dashboards, the work order list/detail/form, attachments panel, action dialogs, shared components | 161 |
| `tests/api-smoke` (Python, optional) | Black-box HTTP checks against a running app: every role, the whole workflow, attachments, soft delete, plant manager actions, e-mails | about 375 checks |
| `tests/ui-e2e` (Playwright, optional) | Browser checks against a running app: each role's screens, view/download, supervisor delete, plant manager complete/cancel/reassign | about 145 checks |

### Run them

```bash
dotnet test Mwo.sln                          # domain rules + API integration tests
cd frontend && npm test                      # frontend unit tests (add -- --watch=false in CI)
```

The API integration tests start the whole application in-process, so they need a database. By default they use a throw-away **SQLite** file per run and need nothing installed. To run the same tests against **SQL Server** (closest to production), point them at an empty database:

```powershell
$env:MWO_TEST_CONNECTION = "Server=(localdb)\MSSQLLocalDB;Database=MwoTests;Trusted_Connection=True;TrustServerCertificate=True"
dotnet test tests/Mwo.Api.Tests
```

The tests set their own JWT key, e-mail and attachment folders (all temporary) and turn the background jobs off, so they never touch your development data or send real mail.

### Code coverage

One command runs every test with coverage and builds the reports under `coverage/` (backend) and `frontend/coverage/` (frontend):

```powershell
./scripts/coverage.ps1                  # macOS / Linux: ./scripts/coverage.sh
./scripts/coverage.ps1 -BackendOnly     # or -FrontendOnly      (shell: --backend-only / --frontend-only)
```

* Backend: `dotnet test` with the coverlet collector (`coverlet.runsettings`: only the four `Mwo.*` assemblies, generated EF migrations excluded), then ReportGenerator → `coverage/backend/report/index.html` and `Summary.txt`.
* Frontend: `npm run test:coverage` (Vitest with V8) → `frontend/coverage/index.html`. **The run fails if coverage drops below the thresholds in `frontend/angular.json`:** statements 90 %, branches 85 %, functions 90 %, lines 90 %.
* CI (`.github/workflows/ci.yml`) runs both, prints the backend summary in the run page, and uploads both HTML reports as artifacts.

#### Measured results

**Frontend (measured with `npm run test:coverage`, 161 tests):**

| Statements | Branches | Functions | Lines |
|-----------:|---------:|----------:|------:|
| 96.97 % | 91.08 % | 94.13 % | 96.86 % |

**Backend (111 domain tests + 143 API integration tests).** The build environment this version was written in could not download NuGet packages, so the real coverlet run could not be done there and **no backend line or branch percentage is claimed here**. What was measured instead is *method* coverage: the build was compiled against stand-ins for xUnit and the database, all 254 tests were run, and the methods that executed were counted.

| Assembly | Hand-written methods executed by the tests |
|----------|-------------------------------------------:|
| Mwo.Domain | 149 / 150 (99.3 %) |
| Mwo.Application | 75 / 75 (100 %) |
| Mwo.Infrastructure | 145 / 156 (92.9 %) |
| Mwo.Api | 73 / 78 (93.6 %) |
| **Total** | **442 / 459 (96.3 %)** |

This is an approximation, not line coverage: a method counts as covered if it ran at all, even if some of its branches never did. A stricter count that also includes lambdas and `async` bodies gave 72.4 % (1,311 of 1,810), because the stand-in database could not exercise provider-specific paths such as real SQL Server errors, SMTP and ClamAV sockets. Expect the real coverlet line coverage to land between those two figures. **Run `./scripts/coverage.ps1` once and paste the figures from `coverage/backend/report/Summary.txt` into the table below** (the CI run summary shows the same numbers):

| Assembly | Line | Branch |
|----------|-----:|-------:|
| Mwo.Domain | _fill in after the first run_ | |
| Mwo.Application | | |
| Mwo.Infrastructure | | |
| Mwo.Api | | |

## 10. Security notes

- Passwords are stored as salted hashes; login errors do not reveal whether a user exists; repeated failures lock the account for 15 minutes.
- The token is an `HttpOnly` + `SameSite=Strict` cookie; unsafe requests also need an `X-Requested-With` header (CSRF defence). Scripts and Swagger can use a bearer token from `/api/auth/token`.
- A Content-Security-Policy (`default-src 'self'`, no inline scripts), `nosniff`, `frame-ancestors 'none'` and referrer policy are sent on every page.
- Attachments are stored outside the web root under generated names, opened inline only for PDF, PNG, JPG and TXT (sandboxed, `nosniff`, never cached) and downloaded for everything else. Only the roles in section 7 can open them, and only after a clean malware scan.
- Roles are checked in controllers (policies) **and** again in the services and the domain; a missing check in one layer does not open the door. The plant manager can reach only work orders on the watch-list; anything else answers `404`.
- SMTP credentials and the JWT key live in user-secrets or environment variables, never in a committed file.

## 11. Known limits of this build

Read `docs/decisions/` for the reasoning. The short version:

- The pack asked for a 25 MB attachment limit and a Teams notification. This build keeps 3 MB and e-mail only.
- Files are kept on disk (`Attachments:RootPath`), not in cloud blob storage. Back that folder up with the database.
- The malware scan is a built-in signature check unless you configure ClamAV.
- Soft-deleted work orders are readable only by the supervisor who owned or deleted them. There is no "restore" screen; an administrator can clear `IsDeleted` in the database if one is ever needed (the history row of the deletion stays).
- The seed data is dated around 2 December 2026, so the overdue counts change as time passes.
- Offline builds without access to nuget.org can pass `-p:UseBannedApiAnalyzer=false`.
