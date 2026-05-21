#!/usr/bin/env sh
#
# FinOps: prune CI/CD artifacts (ECR images, S3 archived logs, CloudWatch Logs retention).
# Safe by default — dry_run=true. To apply: dry_run=false confirm=yes
#
# Examples:
#   ./finops-cleanup.sh
#   ./finops-cleanup.sh dry_run=false confirm=yes
#   ./finops-cleanup.sh skip_ecr=true s3_retention_days=7

set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/lib/args.sh"
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/lib/finops_common.sh"

usage() {
  cat <<'EOF'
Usage: finops-cleanup.sh [options]

Runs (by default in dry-run mode):
  1. ECR — keep N newest images per service, optional untagged cleanup
  2. S3   — delete archived logs older than retention_days
  3. CloudWatch Logs — set retention on CI log group

Global:
  dry_run                true (default) | false
  confirm                yes required when dry_run=false
  aws_region             AWS region (default: eu-west-3)
  skip_ecr               Skip ECR prune (default: false)
  skip_s3                Skip S3 prune (default: false)
  skip_cloudwatch        Skip CloudWatch (default: false)

ECR (passed to ecr/prune_image.sh):
  ecr_repository_namespace   default: aws-ci
  ecr_keep_count               default: 10
  ecr_delete_untagged          default: true

S3 (passed to s3/prune_logs.sh):
  s3_bucket                    or S3_LOG_BUCKET
  s3_retention_days            default: 30
  s3_environments              default: preprod,prod

CloudWatch (passed to cloudwatch/logs_retention.sh):
  cloudwatch_log_group         default: aws-ci/gitlab-ci
  cloudwatch_retention_days    default: 14

Examples:
  ./finops-cleanup.sh
  ./finops-cleanup.sh dry_run=false confirm=yes ecr_keep_count=15
  ./finops-cleanup.sh skip_s3=true cloudwatch_retention_days=7
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

load_args "$@" || exit 1

aws_region="${aws_region:-${AWS_REGION:-eu-west-3}}"
dry_run="${dry_run:-${FINOPS_DRY_RUN:-true}}"
confirm="${confirm:-${FINOPS_CONFIRM:-}}"
skip_ecr="${skip_ecr:-false}"
skip_s3="${skip_s3:-false}"
skip_cloudwatch="${skip_cloudwatch:-false}"

ecr_namespace="${ecr_repository_namespace:-${ECR_REPOSITORY_NAMESPACE:-}}"
ecr_keep_count="${ecr_keep_count:-${FINOPS_ECR_KEEP_COUNT:-10}}"
ecr_delete_untagged="${ecr_delete_untagged:-${FINOPS_ECR_DELETE_UNTAGGED:-true}}"

s3_bucket="${s3_bucket:-${S3_LOG_BUCKET:-}}"
s3_retention_days="${s3_retention_days:-${FINOPS_S3_RETENTION_DAYS:-30}}"
s3_environments="${s3_environments:-${FINOPS_S3_ENVIRONMENTS:-preprod,prod}}"

cloudwatch_log_group="${cloudwatch_log_group:-${CI_CLOUDWATCH_LOG_GROUP:-}}"
cloudwatch_retention_days="${cloudwatch_retention_days:-${FINOPS_LOG_RETENTION_DAYS:-14}}"

_common_args="dry_run=${dry_run} confirm=${confirm} aws_region=${aws_region}"

echo "########################################"
echo "# FinOps cleanup — mode=$(finops_mode_label)"
echo "# Region: ${aws_region}"
echo "########################################"

if ! finops_dry_run_enabled && ! finops_confirm_ok; then
  echo "NOTE: dry_run=false without confirm=yes — destructive steps run in preview-only mode."
fi

if [ "${skip_ecr}" != "true" ]; then
  sh "${SCRIPT_DIR}/ecr/prune_image.sh" \
    ecr_repository_namespace="${ecr_namespace}" \
    keep_count="${ecr_keep_count}" \
    delete_untagged="${ecr_delete_untagged}"
else
  echo "=== ECR prune — skipped ==="
fi

if [ "${skip_s3}" != "true" ]; then
  if [ -z "${s3_bucket}" ]; then
    echo "=== S3 prune — skipped (S3_LOG_BUCKET / s3_bucket not set) ==="
  else
    sh "${SCRIPT_DIR}/s3/prune_logs.sh" \
      "${_common_args}" \
      s3_bucket="${s3_bucket}" \
      retention_days="${s3_retention_days}" \
      environments="${s3_environments}"
  fi
else
  echo "=== S3 prune — skipped ==="
fi

if [ "${skip_cloudwatch}" != "true" ]; then
  sh "${SCRIPT_DIR}/cloudwatch/logs_retention.sh" \
    "${_common_args}" \
    log_group_name="${cloudwatch_log_group}" \
    retention_days="${cloudwatch_retention_days}"
else
  echo "=== CloudWatch Logs — skipped ==="
fi

echo "########################################"
echo "# FinOps cleanup finished ($(finops_mode_label))"
if finops_dry_run_enabled; then
  echo "# To apply: dry_run=false confirm=yes ./finops-cleanup.sh"
fi
echo "########################################"
