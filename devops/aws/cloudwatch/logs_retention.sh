#!/usr/bin/env sh
#
# FinOps: set CloudWatch Logs retention on the GitLab CI log group.
#
# Examples:
#   ./logs_retention.sh
#   ./logs_retention.sh retention_days=7 dry_run=false confirm=yes

set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/../lib/args.sh"
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/../lib/finops_common.sh"

usage() {
  cat <<'EOF'
Usage: logs_retention.sh [options]

Optional:
  aws_region             AWS region (default: eu-west-3)
  log_group_name         Log group (default: aws-ci/gitlab-ci)
  retention_days         Retention in days (default: 14)
  dry_run                Report only (default: true)
  confirm                Set to yes with dry_run=false to apply

Examples:
  ./logs_retention.sh
  ./logs_retention.sh retention_days=7 dry_run=false confirm=yes
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

load_args "$@" || exit 1

aws_region="${aws_region:-${AWS_REGION:-eu-west-3}}"
log_group_name="${log_group_name:-${CI_CLOUDWATCH_LOG_GROUP:-}}"
retention_days="${retention_days:-${FINOPS_LOG_RETENTION_DAYS:-14}}"

export AWS_DEFAULT_REGION="${aws_region}"

echo "=== CloudWatch Logs retention (mode=$(finops_mode_label), group=${log_group_name}, days=${retention_days}) ==="

_found=$(aws logs describe-log-groups \
  --log-group-name-prefix "${log_group_name}" \
  --region "${aws_region}" \
  --query 'logGroups[?logGroupName==`'"${log_group_name}"'`].logGroupName | [0]' \
  --output text 2>/dev/null || echo "")

if [ "${_found}" != "${log_group_name}" ]; then
  echo "Log group ${log_group_name} not found — skip (create it on first pipeline deploy)"
  exit 0
fi

_current=$(aws logs describe-log-groups \
  --log-group-name-prefix "${log_group_name}" \
  --region "${aws_region}" \
  --query 'logGroups[?logGroupName==`'"${log_group_name}"'`].retentionInDays | [0]' \
  --output text 2>/dev/null || echo "None")

echo "Current retention: ${_current} day(s)"

if [ "${_current}" = "${retention_days}" ]; then
  echo "Retention already ${retention_days} days — nothing to do"
  exit 0
fi

finops_exec aws logs put-retention-policy \
  --log-group-name "${log_group_name}" \
  --retention-in-days "${retention_days}" \
  --region "${aws_region}"

echo "CloudWatch Logs retention done."
