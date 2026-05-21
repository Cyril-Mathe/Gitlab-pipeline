#!/usr/bin/env sh
#
# Compress application logs and upload to S3.
# Path: s3://<bucket>/<env>/YYYY/MM/DD/<hostname>.log.gz
#
# Examples:
#   ./archive_logs.sh s3_bucket=my-app-logs environment=prod hostname=web-01
#   ./archive_logs.sh --s3-bucket=my-app-logs --log-path=/var/log/nginx/access.log

set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/../lib/args.sh"

usage() {
  cat <<'EOF'
Usage: archive_logs.sh [options]

Required:
  s3_bucket              Target bucket (e.g. my-app-logs)

Optional:
  environment            preprod | prod (default: prod)
  hostname               File prefix (default: web-01)
  aws_region             AWS region (default: eu-west-3 or AWS_REGION)
  log_path               Log file to archive (default: docker logs of prod-nginx)
  log_paths              Comma-separated extra paths to concatenate first

Examples:
  ./archive_logs.sh s3_bucket=my-app-logs environment=prod hostname=web-01
  ./archive_logs.sh s3_bucket=my-app-logs log_path=/var/log/app.log environment=preprod
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

load_args "$@" || exit 1

s3_bucket="${s3_bucket:-${S3_LOG_BUCKET:-}}"
environment="${environment:-${DEPLOY_ENVIRONMENT:-prod}}"
hostname="${hostname:-${LOG_HOSTNAME:-web-01}}"
aws_region="${aws_region:-${AWS_REGION:-eu-west-3}}"
log_path="${log_path:-}"
log_paths="${log_paths:-}"
container_name="${container_name:-${EC2_DEPLOY_CONTAINER_NAME:-}}"

if [ -z "${s3_bucket}" ]; then
  echo "ERROR: s3_bucket / S3_LOG_BUCKET is required." >&2
  exit 1
fi

export AWS_DEFAULT_REGION="${aws_region}"
year=$(date -u +%Y)
month=$(date -u +%m)
day=$(date -u +%d)
s3_key="${environment}/${year}/${month}/${day}/${hostname}.log.gz"
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT INT TERM
raw="${tmp_dir}/combined.log"

: > "${raw}"
if [ -n "${log_paths}" ]; then
  IFS=,
  for p in ${log_paths}; do
    if [ -f "$p" ]; then
      echo "=== ${p} ===" >> "${raw}"
      cat "$p" >> "${raw}"
    fi
  done
  unset IFS
fi
if [ -n "${log_path}" ] && [ -f "${log_path}" ]; then
  echo "=== ${log_path} ===" >> "${raw}"
  cat "${log_path}" >> "${raw}"
fi
if [ ! -s "${raw}" ]; then
  if command -v docker >/dev/null 2>&1 && docker ps -a --format '{{.Names}}' | grep -qx "${container_name}"; then
    echo "=== docker logs ${container_name} ===" >> "${raw}"
    docker logs "${container_name}" >> "${raw}" 2>&1 || true
  fi
fi
if command -v docker >/dev/null 2>&1; then
  for c in backend db; do
    if docker ps -a --format '{{.Names}}' | grep -qx "$c"; then
      echo "=== docker logs ${c} ===" >> "${raw}"
      docker logs "$c" >> "${raw}" 2>&1 || true
    fi
  done
fi

if [ ! -s "${raw}" ]; then
  echo "WARNING: No log content collected." >&2
  echo "No logs" > "${raw}"
fi

gzip -c "${raw}" > "${tmp_dir}/${hostname}.log.gz"
dest="s3://${s3_bucket}/${s3_key}"
echo "Uploading ${dest} ..."
aws s3 cp "${tmp_dir}/${hostname}.log.gz" "${dest}" --region "${aws_region}"
echo "Archived: ${dest}"
