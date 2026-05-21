#!/usr/bin/env sh
#
# Create or update a CloudWatch dashboard and two alarms (CPU + ALB 5xx).
#
# Examples:
#   ./watch_config.sh dashboard_name=aws-ci-prod alb_arn=arn:aws:elasticloadbalancing:...
#   ./watch_config.sh --cpu-threshold=80 --http-5xx-threshold=5

set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "${SCRIPT_DIR}/../lib/args.sh"

usage() {
  cat <<'EOF'
Usage: watch_config.sh [options]

Optional:
  aws_region               AWS region (default: eu-west-3)
  dashboard_name           Dashboard name (default: aws-ci-prod)
  alb_arn                  Application Load Balancer ARN (for 5xx / latency widgets)
  alb_target_group_arn     Target group ARN (for unhealthy host alarm)
  cpu_namespace            Metric namespace for CPU (default: AWS/EC2)
  cpu_dimension_name       e.g. InstanceId
  cpu_dimension_value      EC2 instance id (repeat via cpu_instance_ids=i-1,i-2)
  cpu_threshold            CPU alarm threshold % (default: 80)
  http_5xx_threshold       ALB 5xx count threshold (default: 5)
  alarm_sns_topic_arn      SNS topic for alarm actions (optional)
  evaluation_periods       Alarm evaluation periods (default: 2)
  period_seconds           Metric period (default: 300)

Examples:
  ./watch_config.sh dashboard_name=aws-ci-prod alb_arn=arn:aws:elasticloadbalancing:eu-west-3:123:loadbalancer/app/prod-alb/abc
  ./watch_config.sh cpu_threshold=80 http_5xx_threshold=5 alb_target_group_arn=arn:...
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

load_args "$@" || exit 1

aws_region="${aws_region:-${AWS_REGION:-eu-west-3}}"
dashboard_name="${dashboard_name:-${CLOUDWATCH_DASHBOARD_NAME:-}}"
alb_arn="${alb_arn:-${ALB_ARN:-}}"
alb_target_group_arn="${alb_target_group_arn:-${ALB_TARGET_GROUP_ARN:-}}"
cpu_threshold="${cpu_threshold:-${CLOUDWATCH_ALARM_CPU_THRESHOLD:-80}}"
http_5xx_threshold="${http_5xx_threshold:-${CLOUDWATCH_ALARM_5XX_THRESHOLD:-5}}"
alarm_sns_topic_arn="${alarm_sns_topic_arn:-${CLOUDWATCH_ALARM_SNS_TOPIC_ARN:-}}"
evaluation_periods="${evaluation_periods:-2}"
period_seconds="${period_seconds:-300}"
cpu_instance_ids="${cpu_instance_ids:-${EC2_PROD_INSTANCE_IDS:-${EC2_PROD_INSTANCE_ID:-}}}"

export AWS_DEFAULT_REGION="${aws_region}"

# --- Dashboard body ---
dash_file=$(mktemp)
trap 'rm -f "$dash_file"' EXIT INT TERM

alb_suffix=""
if [ -n "${alb_arn}" ]; then
  alb_suffix="${alb_arn##*/loadbalancer/}"
fi

{
  printf '{"widgets":['
  printf '{"type":"text","x":0,"y":0,"width":24,"height":1,"properties":{"markdown":"# %s — production metrics"}}' \
    "$dashboard_name"
  if [ -n "${alb_suffix}" ]; then
    printf ',{"type":"metric","x":0,"y":1,"width":12,"height":6,"properties":{"title":"ALB Request count","view":"timeSeries","region":"%s","metrics":[["AWS/ApplicationELB","RequestCount","LoadBalancer","%s"]]}}' \
      "$aws_region" "$alb_suffix"
    printf ',{"type":"metric","x":12,"y":1,"width":12,"height":6,"properties":{"title":"ALB Target response time","view":"timeSeries","region":"%s","metrics":[["AWS/ApplicationELB","TargetResponseTime","LoadBalancer","%s"]]}}' \
      "$aws_region" "$alb_suffix"
    printf ',{"type":"metric","x":0,"y":7,"width":12,"height":6,"properties":{"title":"ALB HTTP 5xx","view":"timeSeries","region":"%s","metrics":[["AWS/ApplicationELB","HTTPCode_Target_5XX_Count","LoadBalancer","%s"]]}}' \
      "$aws_region" "$alb_suffix"
  fi
  if [ -n "${cpu_instance_ids}" ]; then
    first_id="${cpu_instance_ids%%,*}"
    printf ',{"type":"metric","x":12,"y":7,"width":12,"height":6,"properties":{"title":"EC2 CPU utilization","view":"timeSeries","region":"%s","metrics":[["AWS/EC2","CPUUtilization","InstanceId","%s"]]}}' \
      "$aws_region" "$first_id"
  fi
  printf ']}'
} > "${dash_file}"

echo "Putting dashboard: ${dashboard_name}"
aws cloudwatch put-dashboard \
  --dashboard-name "${dashboard_name}" \
  --dashboard-body "file://${dash_file}"

_alarm_actions=""
if [ -n "${alarm_sns_topic_arn}" ]; then
  _alarm_actions="--alarm-actions ${alarm_sns_topic_arn}"
fi

if [ -n "${cpu_instance_ids}" ]; then
  first_id="${cpu_instance_ids%%,*}"
  echo "Alarm: EC2 CPU > ${cpu_threshold}% (instance ${first_id})"
  # shellcheck disable=SC2086
  aws cloudwatch put-metric-alarm \
    --alarm-name "${dashboard_name}-ec2-cpu-high" \
    --alarm-description "EC2 CPU above ${cpu_threshold}%" \
    --namespace AWS/EC2 \
    --metric-name CPUUtilization \
    --dimensions Name=InstanceId,Value="${first_id}" \
    --statistic Average \
    --period "${period_seconds}" \
    --evaluation-periods "${evaluation_periods}" \
    --threshold "${cpu_threshold}" \
    --comparison-operator GreaterThanThreshold \
    --treat-missing-data notBreaching \
    ${_alarm_actions}
fi

if [ -n "${alb_suffix}" ]; then
  echo "Alarm: ALB target 5xx > ${http_5xx_threshold}"
  # shellcheck disable=SC2086
  aws cloudwatch put-metric-alarm \
    --alarm-name "${dashboard_name}-alb-5xx-high" \
    --alarm-description "ALB target 5xx count above ${http_5xx_threshold}" \
    --namespace AWS/ApplicationELB \
    --metric-name HTTPCode_Target_5XX_Count \
    --dimensions Name=LoadBalancer,Value="${alb_suffix}" \
    --statistic Sum \
    --period "${period_seconds}" \
    --evaluation-periods "${evaluation_periods}" \
    --threshold "${http_5xx_threshold}" \
    --comparison-operator GreaterThanThreshold \
    --treat-missing-data notBreaching \
    ${_alarm_actions}
fi

if [ -n "${alb_target_group_arn}" ]; then
  tg_suffix="${alb_target_group_arn##*/}"
  echo "Alarm: Unhealthy hosts in target group"
  # shellcheck disable=SC2086
  aws cloudwatch put-metric-alarm \
    --alarm-name "${dashboard_name}-tg-unhealthy" \
    --alarm-description "Unhealthy targets in target group" \
    --namespace AWS/ApplicationELB \
    --metric-name UnHealthyHostCount \
    --dimensions Name=TargetGroup,Value="${tg_suffix}" \
    --statistic Maximum \
    --period "${period_seconds}" \
    --evaluation-periods 1 \
    --threshold 1 \
    --comparison-operator GreaterThanOrEqualToThreshold \
    --treat-missing-data notBreaching \
    ${_alarm_actions}
fi

echo "CloudWatch dashboard and alarms configured."
