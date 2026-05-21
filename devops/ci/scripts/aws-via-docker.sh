#!/bin/sh

set -eu

AWS_CLI_IMAGE="${AWS_CLI_IMAGE:-public.ecr.aws/aws-cli/aws-cli:latest}"

if [ -n "${AWS_WEB_IDENTITY_TOKEN_FILE:-}" ] && [ -f "${AWS_WEB_IDENTITY_TOKEN_FILE}" ]; then
  exec docker run --rm \
    -e AWS_ACCESS_KEY_ID \
    -e AWS_SECRET_ACCESS_KEY \
    -e AWS_SESSION_TOKEN \
    -e AWS_DEFAULT_REGION \
    -e AWS_REGION \
    -e AWS_ROLE_ARN \
    -e AWS_ROLE_SESSION_NAME \
    -e AWS_WEB_IDENTITY_TOKEN_FILE \
    -v "${AWS_WEB_IDENTITY_TOKEN_FILE}:${AWS_WEB_IDENTITY_TOKEN_FILE}:ro" \
    "$AWS_CLI_IMAGE" \
    "$@"
fi

exec docker run --rm \
  -e AWS_ACCESS_KEY_ID \
  -e AWS_SECRET_ACCESS_KEY \
  -e AWS_SESSION_TOKEN \
  -e AWS_DEFAULT_REGION \
  -e AWS_REGION \
  -e AWS_ROLE_ARN \
  -e AWS_ROLE_SESSION_NAME \
  -e AWS_WEB_IDENTITY_TOKEN_FILE \
  "$AWS_CLI_IMAGE" \
  "$@"
