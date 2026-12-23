# Overview

Confine is a Flask backend that takes a free-text music search, enriches it through external APIs and an LLM-based parser, and returns structured, cached results to authenticated users. It was built to explore production-style backend patterns — async task orchestration, caching, auth, resilience, observability, and cloud infrastructure — in a project small enough to reason about end to end but real enough to deploy on AWS.

## What it does

A user submits a search (e.g. a track or an artist). The request is validated, queued as a background job, and resolved through a layered lookup: cache first, then external APIs (MusixMatch for metadata, OpenRouter for AI-assisted parsing of ambiguous input), with results persisted for reuse. The user then works with results in a tabbed workspace, moving items through analysis and processing steps.

- Authenticated search with JWT access/refresh tokens
- Async processing via Celery, so slow third-party API calls never block a request
- Postgres-backed cache layer to avoid redundant external API calls
- Redis-backed circuit breaker that stops hammering failing upstream APIs
- Structured, consistent JSON responses across every endpoint
- Request correlation IDs that trace a single request across Flask and Celery
- Prometheus metrics, SLO recording rules, and burn-rate alerts
- Audit logging for security-relevant user actions
- AWS infrastructure (VPC, EKS, RDS, ElastiCache, ECR, IAM) defined as code with Terraform, with plan/apply and image deploys automated through GitHub Actions

## Why these design choices

- **Celery + Redis, not synchronous calls** — MusixMatch and OpenRouter both have latency and rate limits I don't control. Making the search endpoint async means a slow or rate-limited upstream call never blocks the request thread, and retries/backoff can be handled centrally instead of per-caller.
- **Postgres cache before external calls** — repeated searches for the same artist/track are common; hitting the database first meaningfully cuts external API usage and latency on warm queries.
- **Circuit breaker on upstream APIs** — after 5 failures within 60 seconds the breaker opens for 30 seconds and callers get a fast `503 UPSTREAM_UNAVAILABLE` instead of queueing doomed requests. State lives in Redis so every web and worker replica shares the same view of an upstream's health.
- **Centralized response contract (`ok` / `code` / `message` / `data`)** — every route returns the same shape whether it succeeds or fails, which makes the frontend's error handling and any future API consumer's integration trivial and predictable.
- **Request IDs propagated through Celery** — once work leaves the Flask process and enters a task queue, tracing a single user action across logs gets hard fast. Binding a request ID at the entrypoint and threading it through task signals keeps that traceable.
- **Prometheus pull-based metrics with SLO alerting** — metrics are exposed at `/metrics` and scraped declaratively. Alerts are defined against an SLO (99.5% availability, 95% of requests under 0.5s) using multi-window burn rates, so pages fire on real user impact rather than noisy thresholds.
- **Terraform for AWS, not click-ops** — the network, cluster, data stores and CI access are code, so the environment is reproducible, reviewable in version control, and can be torn down to stop billing.
- **Kubernetes for the runtime** — separate web and worker Deployments scale independently, with health probes for self-healing and rolling updates.

## Tech stack

**Backend:** Python, Flask (app factory + Blueprints), SQLAlchemy, Marshmallow, Celery, Alembic
**Infra:** PostgreSQL, Redis, Docker / docker-compose, Kubernetes, Gunicorn
**Cloud:** AWS (VPC, EKS, RDS, ElastiCache, ECR, IAM/IRSA, Secrets Manager, S3), Terraform
**Observability:** Prometheus (`prometheus_client`, ServiceMonitor, PrometheusRule), Sentry (error monitoring), request correlation IDs
**External services:** MusixMatch API, OpenRouter (LLM parsing)
**CI/CD & security:** GitHub Actions (OIDC), pytest, Trivy, pip-audit, Bandit, gitleaks, CodeQL, Checkov, Dependabot

## Architecture

```text
app/
├── auth/              # Registration, login, logout, session status, token refresh
├── cache/             # Cache lookup and result storage logic
├── celery/            # Task definitions, worker config, and signals
├── logic/             # Search and cache pipeline orchestration
├── services/          # MusixMatch and OpenRouter API clients
├── search/            # Search routes and database queries
├── tabs/              # Tab result building and transformation routes
├── static/            # Frontend JavaScript for auth, session, and index flows
├── audit.py           # Audit logging helper
├── breaker.py         # Redis-backed circuit breaker for upstream APIs
├── errors.py          # Centralized API success/error response helpers and handlers
├── metrics.py         # Prometheus metric definitions (HTTP, cache, breaker, Celery)
├── observability.py   # Request ID binding, HTTP metrics, and /metrics endpoint
├── models.py          # SQLAlchemy ORM models
├── schemas.py         # Marshmallow validation schemas and AI response validators
├── extensions.py      # Shared extensions (db, celery, jwt, limiter)
├── logger.py          # Logging configuration
├── prompts.py         # AI prompt templates
├── routes.py          # HTML page routes
├── database.py        # Database bootstrap helpers
└── __init__.py        # App factory

alembic/                # Database migration scripts
.github/workflows/      # GitHub Actions CI (tests + Docker build)
k8s/                    # Kubernetes manifests, ServiceMonitor, PrometheusRule, and EKS overlay
scripts/                # Load tests and the EKS deploy script
terraform/              # AWS infrastructure as code (network, EKS, RDS, ElastiCache, ECR, IAM)
notes/                  # AWS traffic-flow and monitoring write-ups
tests/                  # Pytest test suite
Dockerfile              # Container image definition
docker-compose.yml      # Local development services
docker-compose.prod.yml # Production-style compose services
run.py                  # Development entrypoint
wsgi.py                 # Production WSGI entrypoint
```

### Request flow

1. A user authenticates through `/auth/register` or `/auth/login` and receives a JWT access/refresh pair.
2. Protected routes use the JWT identity to scope data to the current user.
3. A search is submitted to `/search/`, validated with Marshmallow, and dispatched as a Celery chain.
4. The chain checks the Postgres cache first, falls back to MusixMatch for raw data, and uses OpenRouter to parse ambiguous or unstructured input. Upstream calls pass through the circuit breaker. Results are written to Redis-backed tab state.
5. Workspace actions under `/tabs/*` move results through analysis and processing steps.
6. Every response — success or failure — follows the same JSON contract, with request correlation data attached for tracing, and updates the Prometheus request metrics.

## API reference

All successful responses follow:

```json
{
  "ok": true,
  "code": "SEARCH_SUCCESS",
  "message": "Search completed successfully.",
  "data": {}
}
```

All error responses follow:

```json
{
  "ok": false,
  "code": "VALIDATION_ERROR",
  "message": "Request validation failed.",
  "details": {}
}
```

| Area    | Endpoint                      | Description                              |
|---------|-------------------------------|------------------------------------------|
| Auth    | `POST /auth/register`         | Create a new user                        |
| Auth    | `POST /auth/login`            | Authenticate, issue JWT pair             |
| Auth    | `POST /auth/logout`           | Revoke current token                     |
| Auth    | `GET /auth/session-status`    | Check current session validity           |
| Auth    | `POST /auth/refresh`          | Exchange refresh token for access token  |
| Search  | `POST /search/`               | Submit a search, dispatches Celery chain |
| Tabs    | `POST /tabs/add_to_panel`     | Add an item to the workspace             |
| Tabs    | `POST /tabs/remove_from_panel`| Remove an item from a panel              |
| Tabs    | `POST /tabs/analyze_items`    | Run analysis on workspace items          |
| Tabs    | `POST /tabs/process_items`    | Process user input                       |
| Ops     | `GET /health`                 | Liveness/readiness probe target          |
| Ops     | `GET /metrics`                | Prometheus metrics scrape endpoint       |

## Observability (Prometheus)

Metric objects are defined in `app/metrics.py` and updated from `app/observability.py` (HTTP), `app/celery/signals.py` (tasks), `app/cache/cache.py` (cache), and `app/breaker.py` (circuit breaker).

| Metric | Type | Labels | Purpose |
|--------|------|--------|---------|
| `http_requests_total` | Counter | `method`, `endpoint`, `status` | Request volume and error rate |
| `http_request_duration_seconds` | Histogram | `method`, `endpoint` | Request latency (0.05s–10s buckets) |
| `cache_operations_total` | Counter | `operation` (`hit` / `miss` / `set` / `stale`) | Cache effectiveness |
| `circuit_breaker_trips_total` | Counter | `name` | How often an upstream trips the breaker |
| `circuit_breaker_open` | Gauge | `name` | Breaker state (1 = open, 0 = closed) |
| `celery_task_total` | Counter | `task`, `status` (`success` / `failure` / `retry`) | Background task outcomes |
| `celery_task_duration_seconds` | Histogram | `task` | Background task latency (0.1s–30s buckets) |

### Scraping and alerting

- `k8s/servicemonitor.yaml` tells Prometheus to scrape `/metrics` every 30s from Services labelled `app=confine-web`.
- `k8s/prometheusrule.yaml` defines the SLOs and alerts:

| Rule | Type | Meaning |
|------|------|---------|
| `confine:error_ratio:rate5m` / `rate1h` | Recording | Share of requests returning 5xx over 5m / 1h |
| `ConfineErrorBudgetFastBurn` | Alert (`page`) | Error budget (99.5% SLO) burning 14.4× too fast, confirmed on both 1h and 5m windows |
| `ConfineLatencySLOBreach` | Alert (`ticket`) | Fewer than 95% of requests finishing in under 0.5s for 15 minutes |

The only link between `metrics.py` and the rule files is the metric and label names, so renaming a metric requires updating the rules. See `notes/monitoring/metrics.txt` for the full data-flow walkthrough.

## Infrastructure (AWS + Terraform)

Everything runs in `eu-north-1` and is defined in `terraform/`.

```
GitHub Actions ──OIDC──> IAM roles ──> ECR (images)
                                   └─> EKS (web + Celery pods) ──> RDS Postgres
                                            │                  └─> ElastiCache Redis
                                            └─ IRSA role ──> Secrets Manager (app keys)
```

| File | What it creates |
|------|-----------------|
| `main.tf` | VPC (2 AZs, public and private subnets, one NAT) and the EKS cluster with a managed node group. Also gives the CI role `kubectl` access to the app namespace |
| `data.tf` | RDS Postgres and ElastiCache Redis in private subnets, reachable only from the EKS nodes. RDS generates its own password and stores it in Secrets Manager |
| `ecr.tf` | Image repository with immutable tags, scan on push and a lifecycle policy |
| `secrets_iam.tf` | Secrets Manager secret for the app keys, and an IRSA role so only the app's service account can read it |
| `github_oidc.tf` | GitHub OIDC provider plus two roles: **ci** (push to ECR, deploy to EKS) and **apply** (Terraform) |
| `variables.tf`, `outputs.tf`, `versions.tf` | Inputs (see `terraform.tfvars.example`), outputs, provider versions and default tags |
| `bootstrap/` | One-off S3 bucket for remote state |

### First-time setup

```bash
# 1. remote state bucket (once)
cd terraform/bootstrap && terraform init && terraform apply

# 2. main stack
cd .. && cp backend.tf.example backend.tf   # put your account id in the bucket name
cp terraform.tfvars.example terraform.tfvars
terraform init && terraform apply

# 3. point kubectl at the cluster
aws eks update-kubeconfig --name confine --region eu-north-1
```

Then put the app keys in the secret created by Terraform (`SECRET_KEY`, `JWT_SECRET_KEY`, `MUSIXMATCH_APIKEY`, `OPENROUTER_APIKEY`, optionally `OPENROUTER_MODEL` and `SENTRY_DSN`):

```bash
aws secretsmanager put-secret-value --secret-id confine/app --secret-string file://secrets.json
```

State is kept in S3 with lockfile locking. RDS, ElastiCache, EKS and the NAT Gateway bill hourly, so run `terraform destroy` when you're done (set `db_deletion_protection = false` first).

Known gaps: Redis in-transit TLS needs app changes, the EKS endpoint is public, there is a single NAT, and the apply role has admin access. Every accepted Checkov finding and its reason is listed in `.checkov.yaml`. See `notes/aws/aws_architecture.txt` for the traffic flow.

## Kubernetes

Manifests in `k8s/`:

| Manifest | Purpose |
|----------|---------|
| `web-development.yaml` | Flask/Gunicorn Deployment (2 replicas) with resource limits and `/health` readiness and liveness probes |
| `web-service.yaml` | Service exposing the web pods (named `http` port used by the ServiceMonitor) |
| `worker-deployment.yaml` | Celery worker Deployment, scaled independently of the web tier |
| `redis-deployment.yaml` / `redis-service.yaml` | Redis broker, tab state, and circuit breaker state |
| `postgres-deployment.yaml` / `postgres-service.yaml` | PostgreSQL database |
| `configmap.yaml` | Non-secret application configuration |
| `servicemonitor.yaml` | Prometheus scrape configuration |
| `prometheusrule.yaml` | SLO recording rules and alerts |

```bash
kubectl apply -f k8s/
kubectl get pods
```

For EKS, `k8s/overlays/eks` reuses these manifests but pulls the image from ECR, points at the managed RDS and ElastiCache endpoints instead of the in-cluster Postgres and Redis, and runs under the IRSA service account. It is rendered and applied by `scripts/deploy_eks.sh` (see CI/CD).

The ServiceMonitor and PrometheusRule require the Prometheus Operator (for example via the `kube-prometheus-stack` Helm chart, release name `monitoring`).

## Running locally

```bash
git clone https://github.com/dking1077/confine-web-app.git
cd confine-web-app
cp .env.example .env   # add your MusixMatch / OpenRouter keys
docker-compose up --build
```

This starts the Flask app, Celery worker, PostgreSQL, and Redis. Migrations run via Alembic:

```bash
alembic upgrade head
```

Metrics are available locally at `http://localhost:<port>/metrics`.

## Testing

```bash
python3 -m pytest tests/ -v
```

Tests focus on verifying that the centralized API response contract holds across both application routes and underlying services under various failure modes:

    - Unauthenticated Access: Requests missing valid JWT credentials to protected routes return a consistent 401 envelope.
    - Input & Schema Validation: Marshmallow validation failures return a structured 400 envelope containing field-level details.
    - Unknown Endpoints: Invalid or unmapped routes return a consistent 404 JSON envelope instead of Flask's default HTML error page.
    - Service Integration & Failures: External service interactions (e.g., Musixmatch API calls, OpenRouter LLM parsing) gracefully handle upstream timeouts, retries, and malformed responses.

## CI/CD

Three workflows plus Dependabot, all in `.github/`.

| Workflow | Runs on | Steps |
|----------|---------|-------|
| `ci.yml` | PRs and pushes | `pytest`, `pip-audit`, `bandit`, then a Docker build with a Trivy scan that fails on HIGH/CRITICAL. On `main` it also pushes the image to ECR (tagged with the commit SHA) and deploys it to EKS |
| `terraform.yml` | changes under `terraform/` | `fmt`, `validate` and Checkov (blocking). On `main` it also runs `plan` and `apply` |
| `security.yml` | PRs, pushes, weekly | gitleaks secret scan and CodeQL |
| `dependabot.yml` | weekly | pip, Docker, GitHub Actions and Terraform updates |

**Application path:** PR → tests and scans → merge → image pushed to ECR → `scripts/deploy_eks.sh` (approval on the `production` environment).

**Infrastructure path:** PR → fmt, validate, Checkov → merge → `terraform apply` (approval on the `terraform-apply` environment).

### How it authenticates to AWS

There are no AWS keys in GitHub. Jobs request a short-lived token through OIDC and assume a role, and each role's trust policy only accepts tokens from this repo:

| Role | Who can assume it | Can do |
|------|-------------------|--------|
| ci | `main` branch, `production` environment | Push to ECR, read the app secrets, `kubectl` in the app namespace |
| apply | `terraform-apply` environment only | Run Terraform (AdministratorAccess) |

### How a deploy works

`scripts/deploy_eks.sh` looks up the RDS and Redis endpoints, renders `k8s/overlays/eks` with the new image tag, applies it, syncs secrets from Secrets Manager and waits for the web and worker rollouts. If either fails it runs `kubectl rollout undo`.

### Setting it up

After the first `terraform apply`:

1. Add repo variables `AWS_ROLE_ARN` and `AWS_APPLY_ROLE_ARN` from the Terraform outputs `github_ci_role_arn` and `github_apply_role_arn`.
2. Create the `production` and `terraform-apply` environments in GitHub and add required reviewers.

Until those variables exist, the push, deploy and apply jobs are skipped, so the repo still works without AWS. The private `prompts.py` module is stubbed in CI.

## Deployment

- `Dockerfile` builds a production image served with Gunicorn (`wsgi:app`)
- `docker-compose.prod.yml` defines a production-style multi-service layout
- `terraform/` provisions the AWS network, EKS, RDS, ElastiCache, ECR, IAM and Secrets Manager
- `k8s/` contains Kubernetes manifests for the web service, Celery worker, Redis, PostgreSQL, config, and secrets, plus the Prometheus `ServiceMonitor` and `PrometheusRule`; `k8s/overlays/eks` adapts them for AWS
- `scripts/deploy_eks.sh` is the CD entry point used by `ci.yml`
