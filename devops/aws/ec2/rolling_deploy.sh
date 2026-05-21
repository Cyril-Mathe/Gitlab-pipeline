#!/usr/bin/env sh
# Rolling deploy via SSM + ALB — sourced by GitLab CI (deploy:preprod / deploy:prod).
# On-instance manual deploy: use deploy.sh instead.

rolling_deploy_init() {
  AWS_ACCOUNT_ID_RESOLVED="${AWS_ACCOUNT_ID:-}"
  if [ -z "$AWS_ACCOUNT_ID_RESOLVED" ]; then
    AWS_ACCOUNT_ID_RESOLVED=$(aws sts get-caller-identity --query Account --output text)
  fi
  export REG="${AWS_ACCOUNT_ID_RESOLVED}.dkr.ecr.${AWS_REGION}.amazonaws.com"
  export NS="${ECR_REPOSITORY_NAMESPACE:-}"
  export TAG="${IMAGE_TAG:-${CI_COMMIT_SHORT_SHA}}"
  export IMG_NGINX="${REG}/${NS}/nginx:${TAG}"
  export IMG_BACKEND="${REG}/${NS}/backend:${TAG}"
}

rolling_deploy_notify_ci() {
  if [ -n "${CI_CLOUDWATCH_NAMESPACE:-}" ]; then
    aws cloudwatch put-metric-data \
      --namespace "$CI_CLOUDWATCH_NAMESPACE" \
      --metric-data \
        MetricName=CIPipelineCompleted,Value=1,Unit=Count \
        MetricName=CIPipelineSucceeded,Value=1,Unit=Count
  fi

  if [ -n "${CI_CLOUDWATCH_LOG_GROUP:-}" ]; then
    aws logs create-log-group --log-group-name "$CI_CLOUDWATCH_LOG_GROUP" 2>/dev/null || true
    STREAM="gitlab-${CI_PIPELINE_ID}"
    MSG="pipeline=${CI_PIPELINE_ID} commit=${TAG} nginx=${IMG_NGINX} env=${DEPLOY_ENVIRONMENT:-}"
    TS=$(($(date +%s) * 1000))
    aws logs create-log-stream \
      --log-group-name "$CI_CLOUDWATCH_LOG_GROUP" \
      --log-stream-name "$STREAM" 2>/dev/null || true
    TOKEN=$(aws logs describe-log-streams \
      --log-group-name "$CI_CLOUDWATCH_LOG_GROUP" \
      --log-stream-name-prefix "$STREAM" \
      --limit 1 \
      --query 'logStreams[0].uploadSequenceToken' \
      --output text 2>/dev/null || echo "")
    if [ -z "$TOKEN" ] || [ "$TOKEN" = "None" ]; then
      aws logs put-log-events \
        --log-group-name "$CI_CLOUDWATCH_LOG_GROUP" \
        --log-stream-name "$STREAM" \
        --log-events "timestamp=${TS},message=${MSG}"
    else
      aws logs put-log-events \
        --log-group-name "$CI_CLOUDWATCH_LOG_GROUP" \
        --log-stream-name "$STREAM" \
        --sequence-token "$TOKEN" \
        --log-events "timestamp=${TS},message=${MSG}"
    fi
  fi
}

rolling_deploy_ssm_instance() {
  IID="$1"
  CN="$2"
  HP="$3"
  test -n "$IID" || return 0
  printf '%s' "{\"commands\":[\"set -eu\",\"if command -v dnf >/dev/null 2>&1; then dnf install -y docker aws-cli; elif command -v yum >/dev/null 2>&1; then yum install -y docker aws-cli; else apt-get update -y && apt-get install -y docker.io awscli; fi\",\"systemctl enable --now docker\",\"export AWS_DEFAULT_REGION=${AWS_REGION}\",\"aws ecr get-login-password --region ${AWS_REGION} | docker login --username AWS --password-stdin ${REG}\",\"docker pull ${IMG_NGINX}\",\"docker pull ${IMG_BACKEND}\",\"docker network create aws-ci-net 2>/dev/null || true\",\"docker stop backend db ${CN} 2>/dev/null || true\",\"docker rm backend db ${CN} 2>/dev/null || true\",\"docker run -d --name db --network aws-ci-net -e POSTGRES_USER=app -e POSTGRES_PASSWORD=app -e POSTGRES_DB=app postgres:16-alpine\",\"sleep 10\",\"docker run -d --name backend --network aws-ci-net --network-alias backend -e DATABASE_URL=postgresql://app:app@db:5432/app -e NODE_ENV=production -e PORT=3000 ${IMG_BACKEND}\",\"docker run -d --name ${CN} --network aws-ci-net -p ${HP}:80 --restart unless-stopped ${IMG_NGINX}\",\"sleep 5\",\"curl -sf http://127.0.0.1:${HP}/ >/dev/null || curl -sf http://127.0.0.1:${HP}/api/ >/dev/null || true\"]}" > /tmp/ssm-params.json
  CMD_ID=$(aws ssm send-command \
    --instance-ids "$IID" \
    --document-name "AWS-RunShellScript" \
    --comment "GitLab rolling deploy ${TAG} ${CN}" \
    --parameters file:///tmp/ssm-params.json \
    --query 'Command.CommandId' \
    --output text)
  echo "SSM instance=${IID} CommandId=${CMD_ID}"
  for _i in $(seq 1 150); do
    S=$(aws ssm get-command-invocation \
      --command-id "$CMD_ID" \
      --instance-id "$IID" \
      --query 'Status' \
      --output text 2>/dev/null || echo Pending)
    case "$S" in Success|Failed|Cancelled|TimedOut) break ;; esac
    sleep 2
  done
  aws ssm get-command-invocation \
    --command-id "$CMD_ID" \
    --instance-id "$IID" \
    --query '{Status:Status,Stdout:StandardOutputContent,Stderr:StandardErrorContent}' \
    --output text
  test "$(aws ssm get-command-invocation --command-id "$CMD_ID" --instance-id "$IID" --query 'Status' --output text)" = "Success"
}

rolling_deploy_alb_deregister() {
  TG_ARN="$1"
  IID="$2"
  PORT="${3:-80}"
  test -n "$TG_ARN" || return 0
  test -n "$IID" || return 0
  echo "ALB: deregister ${IID} from ${TG_ARN}"
  aws elbv2 deregister-targets \
    --target-group-arn "$TG_ARN" \
    --targets "Id=${IID},Port=${PORT}" 2>/dev/null || true
  for _i in $(seq 1 60); do
    STATE=$(aws elbv2 describe-target-health \
      --target-group-arn "$TG_ARN" \
      --targets "Id=${IID},Port=${PORT}" \
      --query 'TargetHealthDescriptions[0].TargetHealth.State' \
      --output text 2>/dev/null || echo unused)
    case "$STATE" in unused|draining) sleep 5 ;; *) break ;; esac
  done
}

rolling_deploy_alb_register_wait() {
  TG_ARN="$1"
  IID="$2"
  PORT="${3:-80}"
  test -n "$TG_ARN" || return 0
  test -n "$IID" || return 0
  echo "ALB: register ${IID} and wait healthy"
  aws elbv2 register-targets \
    --target-group-arn "$TG_ARN" \
    --targets "Id=${IID},Port=${PORT}"
  for _i in $(seq 1 60); do
    STATE=$(aws elbv2 describe-target-health \
      --target-group-arn "$TG_ARN" \
      --targets "Id=${IID},Port=${PORT}" \
      --query 'TargetHealthDescriptions[0].TargetHealth.State' \
      --output text 2>/dev/null || echo initial)
    case "$STATE" in healthy) echo "Target ${IID} is healthy"; return 0 ;; esac
    sleep 10
  done
  echo "WARNING: Target ${IID} not healthy yet — check ALB console."
}

rolling_deploy_run() {
  INSTANCE_IDS_CSV="$1"
  TG_ARN="$2"
  CN="$3"
  HP="$4"
  ENV_NAME="$5"
  HOST_IDX=1
  OLD_IFS=${IFS}
  IFS=,
  for IID in ${INSTANCE_IDS_CSV}; do
    IID=$(printf '%s' "$IID" | tr -d ' ')
    test -n "$IID" || continue
    echo "=== Rolling deploy [${ENV_NAME}] instance ${IID} (${HOST_IDX}) tag=${TAG} ==="
    rolling_deploy_alb_deregister "$TG_ARN" "$IID" "$HP"
    rolling_deploy_ssm_instance "$IID" "$CN" "$HP"
    rolling_deploy_alb_register_wait "$TG_ARN" "$IID" "$HP"
    HOST_IDX=$((HOST_IDX + 1))
  done
  IFS=${OLD_IFS}
}

rolling_deploy_archive_logs() {
  ENV_NAME="$1"
  CN="$2"
  BUCKET="${S3_LOG_BUCKET:-}"
  test -n "$BUCKET" || { echo "S3_LOG_BUCKET unset — skip log archive."; return 0; }
  HOST_IDX=1
  OLD_IFS=${IFS}
  IDS="${DEPLOY_INSTANCE_IDS:-}"
  IFS=,
  for IID in ${IDS}; do
    IID=$(printf '%s' "$IID" | tr -d ' ')
    test -n "$IID" || continue
    HOSTNAME="web-$(printf '%02d' "$HOST_IDX")"
    S3_URI="s3://${BUCKET}/${ENV_NAME}/$(date -u +%Y)/$(date -u +%m)/$(date -u +%d)/${HOSTNAME}.log.gz"
    echo "Archiving logs from ${IID} -> ${S3_URI}"
    printf '%s' "{\"commands\":[\"set -eu\",\"export AWS_DEFAULT_REGION=${AWS_REGION}\",\"TMP=\\$(mktemp)\",\"docker logs ${CN} > \\$TMP 2>&1 || true\",\"docker logs backend >> \\$TMP 2>&1 || true\",\"gzip -c \\$TMP | aws s3 cp - ${S3_URI}\"]}" > /tmp/ssm-archive.json
    CMD_ID=$(aws ssm send-command \
      --instance-ids "$IID" \
      --document-name "AWS-RunShellScript" \
      --comment "Archive logs ${ENV_NAME} ${HOSTNAME}" \
      --parameters file:///tmp/ssm-archive.json \
      --query 'Command.CommandId' \
      --output text)
    echo "Archive SSM CommandId=${CMD_ID} instance=${IID}"
    HOST_IDX=$((HOST_IDX + 1))
  done
  IFS=${OLD_IFS}
}
