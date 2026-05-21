#!/usr/bin/env sh
#
# Manual deploy on an EC2 instance (SSH or SSM session).
# Run after: docker is available and instance role can pull from ECR.
#
# Examples:
#   ./deploy.sh aws_region=eu-west-3 aws_account_id=123456789012 ecr_repository_namespace=aws-ci image_tag=abc123def
#   ./deploy.sh --aws-region=eu-west-3 --image-tag=abc123 --container-name=prod-nginx --host-port=80

set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/../lib/args.sh"
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/../lib/stack_deploy.sh"

usage() {
  cat <<'EOF'
Usage: deploy.sh [options]

Required (CLI or environment):
  aws_region                 AWS region (default: eu-west-3)
  aws_account_id             12-digit account ID
  image_tag                  ECR image tag (e.g. CI_COMMIT_SHORT_SHA)

Optional:
  ecr_repository_namespace   ECR prefix (default: aws-ci)
  container_name             Nginx container name (default: app-nginx)
  host_port                  Host port for HTTP (default: 80)

Examples:
  ./deploy.sh aws_region=eu-west-3 aws_account_id=440473053869 image_tag=a1b2c3d4
  ./deploy.sh --aws-region=eu-west-3 --image-tag=a1b2c3d4 --container-name=prod-nginx
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

load_args "$@" || exit 1

aws_region="${aws_region:-${AWS_REGION:-eu-west-3}}"
ecr_repository_namespace="${ecr_repository_namespace:-${ECR_REPOSITORY_NAMESPACE:-}}"
aws_account_id="${aws_account_id:-${AWS_ACCOUNT_ID:-}}"
image_tag="${image_tag:-${IMAGE_TAG:-}}"
container_name="${container_name:-${EC2_DEPLOY_CONTAINER_NAME:-}}"
host_port="${host_port:-${EC2_HOST_PORT:-80}}"

if [ -z "${aws_account_id}" ]; then
  echo "ERROR: aws_account_id / AWS_ACCOUNT_ID is required." >&2
  exit 1
fi
if [ -z "${image_tag}" ]; then
  echo "ERROR: image_tag / IMAGE_TAG is required." >&2
  exit 1
fi

_stack_ensure_docker
_stack_deploy_images \
  "${aws_region}" \
  "${aws_account_id}" \
  "${ecr_repository_namespace}" \
  "${image_tag}" \
  "${container_name}" \
  "${host_port}"
