#!/usr/bin/env sh
#
# FinOps: delete archived log objects older than retention_days.
# Path layout: s3://<bucket>/<env>/YYYY/MM/DD/<hostname>.log.gz
#
# Examples:
#   ./prune_logs.sh s3_bucket=my-app-logs
#   ./prune_logs.sh dry_run=false confirm=yes retention_days=14

set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/../lib/args.sh"
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/../lib/finops_common.sh"

usage() {
  cat <<'EOF'
Usage: prune_logs.sh [options]

Required:
  s3_bucket              Target bucket (or S3_LOG_BUCKET)

Optional:
  aws_region             AWS region (default: eu-west-3)
  environments           Comma-separated prefixes (default: preprod,prod)
  retention_days         Delete objects older than N days (default: 30)
  dry_run                Report only (default: true)
  confirm                Set to yes with dry_run=false to delete

Examples:
  ./prune_logs.sh s3_bucket=my-app-logs
  ./prune_logs.sh s3_bucket=my-app-logs retention_days=7 dry_run=false confirm=yes
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

load_args "$@" || exit 1

s3_bucket="${s3_bucket:-${S3_LOG_BUCKET:-}}"
environments="${environments:-${FINOPS_S3_ENVIRONMENTS:-preprod,prod}}"
retention_days="${retention_days:-${FINOPS_S3_RETENTION_DAYS:-30}}"
aws_region="${aws_region:-${AWS_REGION:-eu-west-3}}"

if [ -z "${s3_bucket}" ]; then
  echo "ERROR: s3_bucket / S3_LOG_BUCKET is required." >&2
  exit 1
fi

export AWS_DEFAULT_REGION="${aws_region}"
cutoff=$(finops_cutoff_iso "${retention_days}")

echo "=== S3 log prune (mode=$(finops_mode_label), bucket=${s3_bucket}, older than ${retention_days}d, cutoff=${cutoff}) ==="

if ! aws s3api head-bucket --bucket "${s3_bucket}" --region "${aws_region}" >/dev/null 2>&1; then
  echo "S3 bucket ${s3_bucket} not found or not accessible — skip"
  exit 0
fi

_prune_prefix() {
  _prefix="${1:?}"
  _token=""

  while :; do
    if [ -n "${_token}" ]; then
      _rows=$(aws s3api list-objects-v2 \
        --bucket "${s3_bucket}" \
        --prefix "${_prefix}" \
        --starting-token "${_token}" \
        --query "Contents[?LastModified<='${cutoff}'].[Key,Size]" \
        --output text)
      _trunc=$(aws s3api list-objects-v2 \
        --bucket "${s3_bucket}" \
        --prefix "${_prefix}" \
        --starting-token "${_token}" \
        --query 'IsTruncated' \
        --output text)
      _token=$(aws s3api list-objects-v2 \
        --bucket "${s3_bucket}" \
        --prefix "${_prefix}" \
        --starting-token "${_token}" \
        --query 'NextContinuationToken' \
        --output text)
    else
      _rows=$(aws s3api list-objects-v2 \
        --bucket "${s3_bucket}" \
        --prefix "${_prefix}" \
        --query "Contents[?LastModified<='${cutoff}'].[Key,Size]" \
        --output text)
      _trunc=$(aws s3api list-objects-v2 \
        --bucket "${s3_bucket}" \
        --prefix "${_prefix}" \
        --query 'IsTruncated' \
        --output text)
      _token=$(aws s3api list-objects-v2 \
        --bucket "${s3_bucket}" \
        --prefix "${_prefix}" \
        --query 'NextContinuationToken' \
        --output text)
    fi

    if [ -n "${_rows}" ] && [ "${_rows}" != "None" ]; then
      printf '%s\n' "${_rows}" | while read -r _key _size; do
        [ -n "${_key}" ] || continue
        _size=${_size:-0}
        echo "  delete: s3://${s3_bucket}/${_key} (${_size} bytes)"
        finops_exec aws s3 rm "s3://${s3_bucket}/${_key}" --region "${aws_region}"
      done
    fi

    case "${_trunc}" in
      True|true) ;;
      *) break ;;
    esac
    case "${_token}" in
      None|'') break ;;
    esac
  done

  echo "S3 prefix ${_prefix}: objects targeted (see lines above)"
}

OLD_IFS=${IFS}
IFS=,
for _env in ${environments}; do
  _env=$(printf '%s' "${_env}" | tr -d ' ')
  [ -n "${_env}" ] || continue
  _prune_prefix "${_env}/"
done
IFS=${OLD_IFS}

echo "S3 prune done."
