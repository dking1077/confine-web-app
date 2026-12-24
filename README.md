# Confine

Confine is a Flask backend for music search. A user submits a free-text search, the request is queued as a Celery job, and the job looks the track up in a cache and the database, then in MusixMatch and OpenRouter (an LLM that parses ambiguous input). Results go into a tabbed workspace where the user can analyse and transform lyrics.

I built it to practise production-style backend patterns: async jobs, caching, auth, resilience, observability and AWS infrastructure as code.

## Features

- JWT auth (access and refresh tokens) with token revocation on logout
- Celery workers so slow third-party calls never block a request
- Redis search cache (12h TTL, plus a 7-day stale copy) in front of Postgres-stored track data
- Single-flight lock so identical concurrent searches make one upstream call
- Redis-backed circuit breaker (5 failures in 60s opens it for 30s, then callers get `503 UPSTREAM_UNAVAILABLE` or the stale cache)
- One JSON response shape for every endpoint, with a request ID carried from Flask into Celery
- Prometheus metrics, SLO alert rules, Sentry, and audit logging
- AWS (VPC, EKS, RDS, ElastiCache, ECR, IAM) defined in Terraform

## Tech stack

- **Backend:** Python, Flask, SQLAlchemy, Marshmallow, Celery, Alembic
- **Data:** PostgreSQL, Redis
- **Runtime:** Docker, Gunicorn, Kubernetes
- **Cloud:** AWS, Terraform
- **Observability:** Prometheus, Sentry
- **CI and security:** GitHub Actions, pytest, Trivy, pip-audit, Bandit, gitleaks, CodeQL, Checkov

## Project layout

```text
app/
├── auth/              # register, login, logout, session status, refresh
├── cache/             # Redis search cache and tab cache
├── celery/            # tasks, worker config, signals
├── logic/             # search pipeline and tab logic
├── search/            # search routes and database queries
├── services/          # MusixMatch and OpenRouter clients
├── tabs/              # workspace routes
├── static/            # frontend JavaScript
├── audit.py           # audit logging
├── breaker.py         # circuit breaker
├── errors.py          # JSON response helpers and error handlers
├── extensions.py      # db, celery, jwt, limiter, redis clients
├── logger.py          # logging setup
├── metrics.py         # Prometheus metric definitions
├── models.py          # SQLAlchemy models
├── observability.py   # request IDs, HTTP metrics, /metrics
├── prompts.py         # LLM prompts (gitignored)
├── routes.py          # HTML pages and /health
├── schemas.py         # Marshmallow schemas, AI response validators
└── __init__.py        # app factory
alembic/               # database migrations
k8s/                   # Kubernetes manifests, ServiceMonitor, PrometheusRule, EKS overlay
scripts/               # load tests (loadtest.py, locustfile.py)
terraform/             # AWS infrastructure
tests/                 # pytest suite
Dockerfile
docker-compose.yml     # local services
docker-compose.prod.yml
run.py                 # dev entrypoint
wsgi.py                # production entrypoint
```

## How a search works

1. The user logs in at `/auth/login` and gets a JWT pair.
2. `POST /search/` validates the input and starts a Celery chain.
3. The chain checks the Redis cache, then Postgres, then calls MusixMatch (and OpenRouter to parse the input). Upstream calls go through the circuit breaker.
4. The result is stored in Postgres and the cache, and added to the user's tabs in Redis.
5. The client polls `GET /search/status/<job_id>` until the job finishes.
6. `/tabs/*` routes move results between panels and run analysis and transforms, also as jobs.

## API

Every response has the same shape:

```json
{ "ok": true, "code": "SEARCH_SUCCESS", "message": "Search completed successfully.", "data": {} }
```

```json
{ "ok": false, "code": "VALIDATION_ERROR", "message": "Request validation failed.", "details": {} }
```

| Endpoint | Description |
|----------|-------------|
| `POST /auth/register` | Create a user |
| `POST /auth/login` | Log in, get a JWT pair |
| `POST /auth/logout` | Revoke the current token |
| `POST /auth/refresh` | Exchange a refresh token for an access token |
| `GET /auth/session-status` | Check the session |
| `POST /search/` | Start a search job |
| `GET /search/status/<job_id>` | Search job status |
| `POST /tabs/add_to_panel` | Add items to a panel |
| `POST /tabs/remove_from_panel` | Remove items from a panel |
| `POST /tabs/analyze_items` | Analyse workspace items (job) |
| `POST /tabs/process_items` | Transform lyrics with chosen concepts and semantics (job) |
| `GET /tabs/status/<job_id>` | Tab job status |
| `GET /health` | Health check |
| `GET /metrics` | Prometheus scrape endpoint |

## Running locally

`app/prompts.py` is gitignored, so you need your own copy before the app will start.

```bash
git clone https://github.com/DKing1077/confine-web-app.git
cd confine-web-app
# create .env with your database and Redis settings and your MusixMatch and OpenRouter keys
docker-compose up --build
alembic upgrade head
```

This starts the Flask app on port 5000, a Celery worker, Postgres and Redis.

```bash
python3 -m pytest tests/ -v
```

Tests check the response contract (401, 400 and 404 envelopes) and how the MusixMatch and OpenRouter clients handle timeouts, retries and bad responses. CI stubs `prompts.py`.

## Metrics and alerts

Metrics are defined in `app/metrics.py`:

| Metric | Type | Purpose |
|--------|------|---------|
| `http_requests_total` | Counter | Request volume and error rate |
| `http_request_duration_seconds` | Histogram | Request latency |
| `cache_operations_total` | Counter | Cache `hit`, `miss`, `set`, `stale` |
| `circuit_breaker_trips_total` | Counter | Breaker trips per upstream |
| `circuit_breaker_open` | Gauge | 1 when the breaker is open |
| `celery_task_total` | Counter | Task `success`, `failure`, `retry` |
| `celery_task_duration_seconds` | Histogram | Task latency |

`k8s/servicemonitor.yaml` scrapes `/metrics` every 30s. `k8s/prometheusrule.yaml` defines the alerts, against a 99.5% availability SLO and a 95% under 0.5s latency SLO:

- `ConfineErrorBudgetFastBurn` pages when the error budget burns 14.4x too fast on both the 1h and 5m windows
- `ConfineLatencySLOBreach` opens a ticket when under 95% of requests finish in 0.5s for 15 minutes

The alert rules depend on the metric and label names, so renaming a metric means updating the rules. These need the Prometheus Operator (for example `kube-prometheus-stack` with release name `monitoring`).

## Kubernetes

`k8s/` has Deployments and Services for web, the Celery worker, Redis and Postgres, plus a ConfigMap, the ServiceMonitor and the PrometheusRule.

```bash
kubectl apply -f k8s/
```

`k8s/overlays/eks` reuses these manifests for AWS: it pulls the image from ECR, points at RDS and ElastiCache instead of the in-cluster Postgres and Redis, and uses the IRSA service account. Its ConfigMap and service account contain `${DB_HOST}`, `${REDIS_HOST}` and `${APP_ROLE_ARN}` placeholders. Fill them in from the Terraform outputs, set the image in `kustomization.yaml`, then:

```bash
kubectl apply -k k8s/overlays/eks
```

## AWS (Terraform)

Everything is in `eu-north-1` and defined in `terraform/`.

| File | Creates |
|------|---------|
| `main.tf` | VPC (2 AZs, public and private subnets, one NAT) and the EKS cluster with a managed node group |
| `data.tf` | RDS Postgres and ElastiCache Redis in private subnets, reachable only from the EKS nodes. RDS keeps its generated password in Secrets Manager |
| `ecr.tf` | Image repository with immutable tags and scan on push |
| `secrets_iam.tf` | Secrets Manager secret for the app keys, and an IRSA role so only the app's service account can read it |
| `github_oidc.tf` | GitHub OIDC provider and two roles: one to push to ECR, one to run Terraform |
| `bootstrap/` | One-off S3 bucket for remote state |

Setup:

```bash
# remote state bucket (once)
cd terraform/bootstrap && terraform init && terraform apply

# main stack
cd .. && cp backend.tf.example backend.tf   # put your account id in the bucket name
cp terraform.tfvars.example terraform.tfvars
terraform init && terraform apply

# kubectl access
aws eks update-kubeconfig --name confine --region eu-north-1
```

Then store the app keys (`SECRET_KEY`, `JWT_SECRET_KEY`, `MUSIXMATCH_APIKEY`, `OPENROUTER_APIKEY`, optionally `OPENROUTER_MODEL` and `SENTRY_DSN`) in the secret Terraform created:

```bash
aws secretsmanager put-secret-value --secret-id confine/app --secret-string file://secrets.json
```

RDS, ElastiCache, EKS and the NAT gateway bill hourly. Run `terraform destroy` when you're done (set `db_deletion_protection = false` first).

Known gaps: no Redis TLS (the app would need changes), the EKS endpoint is public, there is one NAT, and the Terraform role has admin access. Accepted Checkov findings are listed in `.checkov.yaml`.

## CI

| Workflow | Runs on | Does |
|----------|---------|------|
| `ci.yml` | PRs and pushes | pytest, pip-audit, Bandit, Docker build with a Trivy scan. On `main` it also pushes the image to ECR, tagged with the commit SHA |
| `terraform.yml` | changes under `terraform/` | fmt, validate, Checkov. On `main` it also runs plan and apply |
| `security.yml` | PRs, pushes, weekly | gitleaks and CodeQL |

GitHub authenticates to AWS with OIDC, so no AWS keys are stored. After the first `terraform apply`:

1. Add the repo variables `AWS_ROLE_ARN` and `AWS_APPLY_ROLE_ARN` from the outputs `github_ci_role_arn` and `github_apply_role_arn`.
2. Create a `terraform-apply` environment in GitHub with required reviewers.

Until those variables exist the push and apply jobs are skipped.
