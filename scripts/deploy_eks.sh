#!/usr/bin/env bash
# Deploy the app to EKS: sync config/secrets from AWS, roll out the new image,
# and roll back automatically if the rollout does not become healthy.
#
# Usage: scripts/deploy_eks.sh <image-uri>      e.g. 123.dkr.ecr.eu-north-1.amazonaws.com/confine-web-app:<sha>
# Requires: aws, kubectl (with kustomize), jq, envsubst; AWS credentials already configured.
set -euo pipefail

IMAGE="${1:?usage: deploy_eks.sh <image-uri>}"
REGION="${AWS_REGION:-eu-north-1}"
PROJECT="${PROJECT:-confine}"
NAMESPACE="${NAMESPACE:-default}"
ROLLOUT_TIMEOUT="${ROLLOUT_TIMEOUT:-300s}"
OVERLAY="$(cd "$(dirname "$0")/../k8s/overlays/eks" && pwd)"

aws eks update-kubeconfig --name "$PROJECT" --region "$REGION" >/dev/null

# Endpoints come from AWS so they never need to be committed.
DB_HOST="$(aws rds describe-db-instances --db-instance-identifier "$PROJECT-postgres" \
  --query 'DBInstances[0].Endpoint.Address' --output text --region "$REGION")"
REDIS_HOST="$(aws elasticache describe-replication-groups --replication-group-id "$PROJECT-redis" \
  --query 'ReplicationGroups[0].NodeGroups[0].PrimaryEndpoint.Address' --output text --region "$REGION")"
APP_ROLE_ARN="$(aws iam get-role --role-name "$PROJECT-app" --query Role.Arn --output text)"
export DB_HOST REDIS_HOST APP_ROLE_ARN

# Secrets: app keys from confine/app, DB password from the RDS-managed secret.
APP_JSON="$(aws secretsmanager get-secret-value --secret-id "$PROJECT/app" \
  --query SecretString --output text --region "$REGION")"
DB_SECRET_ARN="$(aws rds describe-db-instances --db-instance-identifier "$PROJECT-postgres" \
  --query 'DBInstances[0].MasterUserSecret.SecretArn' --output text --region "$REGION")"
DB_PASS="$(aws secretsmanager get-secret-value --secret-id "$DB_SECRET_ARN" \
  --query SecretString --output text --region "$REGION" | jq -r .password)"
echo "::add-mask::$DB_PASS" 2>/dev/null || true

kubectl -n "$NAMESPACE" create secret generic confine-secrets \
  --from-literal=DB_PASS="$DB_PASS" \
  --from-literal=POSTGRES_PASS="$DB_PASS" \
  --from-literal=SECRET_KEY="$(jq -er .SECRET_KEY <<<"$APP_JSON")" \
  --from-literal=JWT_SECRET_KEY="$(jq -er .JWT_SECRET_KEY <<<"$APP_JSON")" \
  --from-literal=MUSIXMATCH_APIKEY="$(jq -er .MUSIXMATCH_APIKEY <<<"$APP_JSON")" \
  --from-literal=OPENROUTER_APIKEY="$(jq -er .OPENROUTER_APIKEY <<<"$APP_JSON")" \
  --from-literal=OPENROUTER_MODEL="$(jq -r '.OPENROUTER_MODEL // ""' <<<"$APP_JSON")" \
  --from-literal=SENTRY_DSN="$(jq -r '.SENTRY_DSN // ""' <<<"$APP_JSON")" \
  --dry-run=client -o yaml | kubectl -n "$NAMESPACE" apply -f -

# Fill placeholders in the overlay (the runner checkout is ephemeral) and pin the image.
for f in "$OVERLAY/configmap-patch.yaml" "$OVERLAY/serviceaccount.yaml"; do
  envsubst '${DB_HOST} ${REDIS_HOST} ${APP_ROLE_ARN}' <"$f" >"$f.tmp" && mv "$f.tmp" "$f"
done
cd "$OVERLAY"
# The overlay reuses manifests from k8s/, which kustomize only allows with this flag.
RENDER=(kubectl kustomize --load-restrictor LoadRestrictionsNone .)
"${RENDER[@]}" >/dev/null # fail fast on invalid manifests
sed -i.bak "s|newName: .*|newName: ${IMAGE%:*}|; s|newTag: .*|newTag: ${IMAGE##*:}|" kustomization.yaml && rm -f kustomization.yaml.bak

"${RENDER[@]}" | kubectl -n "$NAMESPACE" apply -f -

if ! kubectl -n "$NAMESPACE" rollout status deployment/confine-web --timeout="$ROLLOUT_TIMEOUT" ||
   ! kubectl -n "$NAMESPACE" rollout status deployment/confine-worker --timeout="$ROLLOUT_TIMEOUT"; then
  echo "Rollout failed; rolling back" >&2
  kubectl -n "$NAMESPACE" rollout undo deployment/confine-web
  kubectl -n "$NAMESPACE" rollout undo deployment/confine-worker
  exit 1
fi

echo "Deployed $IMAGE"
