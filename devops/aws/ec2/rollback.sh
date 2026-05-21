#!/usr/bin/env sh
#
# Manual rollback to a previous image tag on the current EC2 instance (< 5 min target).
#
# Examples:
#   ./rollback.sh image_tag=previous_sha aws_account_id=123456789012
#   ./rollback.sh --image-tag=abc123 --container-name=prod-nginx

set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/../lib/args.sh"

usage() {
  cat <<'EOF'
Usage: rollback.sh [options]

Rolls back by re-deploying the stack with a previous ECR tag.

Required:
  image_tag (or rollback_tag)   Previous working tag / commit SHA

Same optional vars as deploy.sh (aws_region, aws_account_id, container_name, …).

Examples:
  ./rollback.sh image_tag=a1b2c3d4 aws_account_id=440473053869
  ./rollback.sh rollback_tag=a1b2c3d4 container_name=prod-nginx
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

load_args "$@" || exit 1

rollback_tag="${rollback_tag:-${image_tag:-${IMAGE_TAG:-${EC2_PREVIOUS_IMAGE_TAG:-}}}}"
if [ -z "${rollback_tag}" ]; then
  echo "ERROR: image_tag, rollback_tag, or EC2_PREVIOUS_IMAGE_TAG is required." >&2
  usage >&2
  exit 1
fi

# Reuse deploy.sh with the previous tag
exec "${SCRIPT_DIR}/deploy.sh" \
  aws_region="${aws_region:-${AWS_REGION:-eu-west-3}}" \
  aws_account_id="${aws_account_id:-${AWS_ACCOUNT_ID:-}}" \
  ecr_repository_namespace="${ecr_repository_namespace:-${ECR_REPOSITORY_NAMESPACE:-}}" \
  image_tag="${rollback_tag}" \
  container_name="${container_name:-${EC2_DEPLOY_CONTAINER_NAME:-}}" \
  host_port="${host_port:-${EC2_HOST_PORT:-80}}"
