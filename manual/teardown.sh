#!/usr/bin/env bash
# Delete the hand-built stack in reverse dependency order.
set -uo pipefail
source "$(dirname "$0")/env.sh" 2>/dev/null
C=ecs-demo; S=ecs-demo-svc

echo "1/8 service (stop tasks first so their network interfaces are released)"
aws ecs update-service --cluster $C --service $S --desired-count 0 >/dev/null 2>&1
aws ecs delete-service --cluster $C --service $S --force >/dev/null 2>&1
aws ecs wait services-inactive --cluster $C --services $S 2>/dev/null

echo "2/8 load balancer (deleting it also deletes its listener)"
ALB_ARN=$(aws elbv2 describe-load-balancers --names ecs-demo-alb --query 'LoadBalancers[0].LoadBalancerArn' --output text 2>/dev/null)
if [ -n "$ALB_ARN" ] && [ "$ALB_ARN" != "None" ]; then
  aws elbv2 delete-load-balancer --load-balancer-arn "$ALB_ARN"
  aws elbv2 wait load-balancers-deleted --load-balancer-arns "$ALB_ARN"
fi

echo "3/8 target group (only possible once no listener points at it)"
[ -n "${TG_ARN:-}" ] && [ "$TG_ARN" != "None" ] && aws elbv2 delete-target-group --target-group-arn "$TG_ARN"

echo "4/8 security groups (task SG first, because it references the ALB SG; retries while network interfaces detach)"
for sg in "${SG:-}" "${ALB_SG:-}"; do
  [ -z "$sg" ] || [ "$sg" = "None" ] && continue
  for i in $(seq 1 20); do
    aws ec2 delete-security-group --group-id "$sg" 2>/dev/null && { echo "   deleted $sg"; break; }
    echo "   $sg still in use, retrying in 15s..."; sleep 15
  done
done

echo "5/8 cluster"
aws ecs delete-cluster --cluster $C >/dev/null 2>&1

echo "6/8 task definitions (deregister, then delete)"
for arn in $(aws ecs list-task-definitions --family-prefix ecs-demo --query 'taskDefinitionArns[]' --output text); do
  aws ecs deregister-task-definition --task-definition "$arn" >/dev/null
done
INACTIVE=$(aws ecs list-task-definitions --family-prefix ecs-demo --status INACTIVE --query 'taskDefinitionArns[]' --output text)
[ -n "$INACTIVE" ] && aws ecs delete-task-definitions --task-definitions $INACTIVE >/dev/null

echo "7/8 log group and IAM role"
aws logs delete-log-group --log-group-name /ecs/ecs-demo 2>/dev/null
aws iam detach-role-policy --role-name ecs-demo-execution \
  --policy-arn arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy 2>/dev/null
aws iam delete-role --role-name ecs-demo-execution 2>/dev/null

echo "8/8 ECR repo and images"
aws ecr delete-repository --repository-name ecs-demo --force >/dev/null 2>&1

echo "Done."
