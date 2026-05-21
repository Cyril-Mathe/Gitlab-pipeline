#!/usr/bin/env sh
# Deploy aws-ci stack on the current host (EC2). Sourced by deploy.sh / rollback.sh.

_stack_ensure_docker() {
  if command -v docker >/dev/null 2>&1; then
    return 0
  fi
  echo "Installing Docker and AWS CLI..."
  if command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y docker aws-cli
  elif command -v yum >/dev/null 2>&1; then
    sudo yum install -y docker aws-cli
  else
    sudo apt-get update -y && sudo apt-get install -y docker.io awscli
  fi
  sudo systemctl enable --now docker
}

_stack_ecr_login() {
  aws_region="${1:?aws_region required}"
  aws_account_id="${2:?aws_account_id required}"
  registry="${aws_account_id}.dkr.ecr.${aws_region}.amazonaws.com"
  export AWS_DEFAULT_REGION="${aws_region}"
  aws ecr get-login-password --region "${aws_region}" \
    | docker login --username AWS --password-stdin "${registry}"
  printf '%s' "${registry}"
}

_stack_deploy_images() {
  aws_region="${1:?}"
  aws_account_id="${2:?}"
  ecr_namespace="${3:?}"
  image_tag="${4:?}"
  container_name="${5:-app-nginx}"
  host_port="${6:-80}"

  registry=$(_stack_ecr_login "${aws_region}" "${aws_account_id}")
  base="${registry}/${ecr_namespace}"
  img_nginx="${base}/nginx:${image_tag}"
  img_backend="${base}/backend:${image_tag}"

  echo "Pulling images (tag=${image_tag})..."
  docker pull "${img_nginx}"
  docker pull "${img_backend}"

  echo "Starting stack (container=${container_name}, port=${host_port})..."
  docker network create aws-ci-net 2>/dev/null || true
  docker stop backend db "${container_name}" 2>/dev/null || true
  docker rm backend db "${container_name}" 2>/dev/null || true
  docker run -d --name db --network aws-ci-net \
    -e POSTGRES_USER=app -e POSTGRES_PASSWORD=app -e POSTGRES_DB=app \
    postgres:16-alpine
  sleep 10
  docker run -d --name backend --network aws-ci-net --network-alias backend \
    -e DATABASE_URL=postgresql://app:app@db:5432/app \
    -e NODE_ENV=production -e PORT=3000 \
    "${img_backend}"
  docker run -d --name "${container_name}" --network aws-ci-net \
    -p "${host_port}:80" --restart unless-stopped \
    "${img_nginx}"

  echo "Deploy complete: ${container_name} on :${host_port} (tag=${image_tag})"
}
