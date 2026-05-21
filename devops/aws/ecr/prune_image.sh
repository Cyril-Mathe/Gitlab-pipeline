#!/usr/bin/env sh
#
# FinOps: prune old ECR images (keep N most recent digests per repository).
#
# Examples:
#   ./prune_image.sh dry_run=true
#   ./prune_image.sh dry_run=false confirm=yes keep_count=15

set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/../lib/args.sh"
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/../lib/finops_common.sh"

usage() {
  cat <<'EOF'
Usage: prune_image.sh [options]

Optional:
  aws_region                 AWS region (default: eu-west-3)
  ecr_repository_namespace   ECR prefix (default: aws-ci)
  ecr_services               Comma-separated repos (default: backend,frontend,nginx)
  keep_count                 Images to keep per repo (default: 10)
  delete_untagged            Remove untagged layers (default: true)
  dry_run                    Report only (default: true)
  confirm                    Set to yes with dry_run=false to delete

Examples:
  ./prune_image.sh
  ./prune_image.sh keep_count=20 dry_run=false confirm=yes
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

load_args "$@" || exit 1

aws_region="${aws_region:-${AWS_REGION:-eu-west-3}}"
ecr_namespace="${ecr_repository_namespace:-${ECR_REPOSITORY_NAMESPACE:-}}"
ecr_services="${ecr_services:-${ECR_SERVICES:-backend,frontend,nginx}}"
keep_count="${keep_count:-${FINOPS_ECR_KEEP_COUNT:-10}}"
delete_untagged="${delete_untagged:-${FINOPS_ECR_DELETE_UNTAGGED:-true}}"

export AWS_DEFAULT_REGION="${aws_region}"

_prune_repo_tagged() {
  _repo="${1:?}"
  _keep="${2:?}"

  _digests=$(aws ecr describe-images \
    --repository-name "${_repo}" \
    --region "${aws_region}" \
    --query 'sort_by(imageDetails,&imagePushedAt)[*].imageDigest' \
    --output text 2>/dev/null || true)

  _total=0
  for _d in ${_digests}; do
    [ -n "${_d}" ] || continue
    _total=$((_total + 1))
  done

  if [ "${_total}" -le "${_keep}" ]; then
    echo "ECR ${_repo}: ${_total} image(s), keep=${_keep} — nothing to prune"
    return 0
  fi

  _delete_count=$((_total - _keep))
  echo "ECR ${_repo}: ${_total} image(s), will remove ${_delete_count} oldest (keep=${_keep})"

  _idx=0
  for _digest in ${_digests}; do
    [ -n "${_digest}" ] || continue
    _idx=$((_idx + 1))
    if [ "${_idx}" -le "${_delete_count}" ]; then
      finops_exec aws ecr batch-delete-image \
        --repository-name "${_repo}" \
        --region "${aws_region}" \
        --image-ids "imageDigest=${_digest}"
    fi
  done
}

_prune_repo_untagged() {
  _repo="${1:?}"
  _json=$(aws ecr list-images \
    --repository-name "${_repo}" \
    --region "${aws_region}" \
    --filter tagStatus=UNTAGGED \
    --query 'imageIds' \
    --output json 2>/dev/null || echo '[]')

  case "${_json}" in
    '[]'|'null'|'')
      echo "ECR ${_repo}: no untagged images"
      return 0
      ;;
  esac

  _count=$(printf '%s' "${_json}" | grep -c imageDigest 2>/dev/null || echo 0)
  echo "ECR ${_repo}: ${_count} untagged image(s)"
  _tmp=$(mktemp)
  printf '%s' "${_json}" > "${_tmp}"
  finops_exec aws ecr batch-delete-image \
    --repository-name "${_repo}" \
    --region "${aws_region}" \
    --image-ids "file://${_tmp}"
  rm -f "${_tmp}"
}

echo "=== ECR prune (mode=$(finops_mode_label), region=${aws_region}) ==="

OLD_IFS=${IFS}
IFS=,
for _svc in ${ecr_services}; do
  _svc=$(printf '%s' "${_svc}" | tr -d ' ')
  [ -n "${_svc}" ] || continue
  _repo="${ecr_namespace}/${_svc}"
  if ! aws ecr describe-repositories --repository-names "${_repo}" --region "${aws_region}" >/dev/null 2>&1; then
    echo "ECR ${_repo}: repository not found — skip"
    continue
  fi
  _prune_repo_tagged "${_repo}" "${keep_count}"
  case "${delete_untagged}" in
    1|true|yes|on) _prune_repo_untagged "${_repo}" ;;
  esac
done
IFS=${OLD_IFS}

echo "ECR prune done."
