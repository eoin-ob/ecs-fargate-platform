export AWS_REGION=eu-west-1
export ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
export REGISTRY=$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com
export VPC=$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query 'Vpcs[0].VpcId' --output text)
export SUBNET=$(aws ec2 describe-subnets --filters Name=vpc-id,Values=$VPC Name=default-for-az,Values=true --query 'Subnets[0].SubnetId' --output text)
export SG=$(aws ec2 describe-security-groups --filters Name=group-name,Values=ecs-demo-task Name=vpc-id,Values=$VPC --query 'SecurityGroups[0].GroupId' --output text)
export SUBNETS=$(aws ec2 describe-subnets --filters Name=vpc-id,Values=$VPC Name=default-for-az,Values=true --query 'Subnets[0:2].SubnetId' --output text | tr '\t' ',')
export ALB_SG=$(aws ec2 describe-security-groups --filters Name=group-name,Values=ecs-demo-alb Name=vpc-id,Values=$VPC --query 'SecurityGroups[0].GroupId' --output text)
export TG_ARN=$(aws elbv2 describe-target-groups --names ecs-demo-tg --query 'TargetGroups[0].TargetGroupArn' --output text)
export ALB_DNS=$(aws elbv2 describe-load-balancers --names ecs-demo-alb --query 'LoadBalancers[0].DNSName' --output text)
