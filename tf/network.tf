locals {
  azs = ["eu-west-1a", "eu-west-1b"] # pinned: the subnet layout won't change when AWS adds an AZ
}

resource "aws_vpc" "main" {
  #checkov:skip=CKV2_AWS_11:Flow logs deferred to the landing zone project; see README trade-offs
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "ecs-demo-vpc" }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "ecs-demo-igw" }
}

# count = 2 creates aws_subnet.public[0] and [1]
resource "aws_subnet" "public" {
  count             = length(local.azs)
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(aws_vpc.main.cidr_block, 8, count.index) # 10.20.0.0/24, 10.20.1.0/24
  availability_zone = local.azs[count.index]
  tags              = { Name = "ecs-demo-public-${local.azs[count.index]}" }
}

# A subnet is only "public" because its route table sends 0.0.0.0/0 to an internet gateway
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
  tags = { Name = "ecs-demo-public" }
}

resource "aws_route_table_association" "public" {
  count          = length(aws_subnet.public)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# --- Security groups ---
resource "aws_security_group" "alb" {
  name        = "ecs-demo-alb"
  description = "Public HTTP to the ALB"
  vpc_id      = aws_vpc.main.id
}

resource "aws_security_group" "tasks" {
  name        = "ecs-demo-tasks"
  description = "ECS tasks: inbound from ALB only"
  vpc_id      = aws_vpc.main.id
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  #checkov:skip=CKV_AWS_260:Public ALB is meant to accept HTTP from the internet
  description       = "HTTP from the internet to the ALB"
  security_group_id = aws_security_group.alb.id
  cidr_ipv4         = "0.0.0.0/0" # or "<your-ip>/32" to keep it private like before
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_tasks" {
  description                  = "ALB to tasks on the app port"
  security_group_id            = aws_security_group.alb.id
  referenced_security_group_id = aws_security_group.tasks.id # = --source-group
  from_port                    = 8080
  to_port                      = 8080
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "tasks_from_alb" {
  description                  = "Tasks accept traffic from the ALB only"
  security_group_id            = aws_security_group.tasks.id
  referenced_security_group_id = aws_security_group.alb.id
  from_port                    = 8080
  to_port                      = 8080
  ip_protocol                  = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "tasks_https" {
  description       = "Tasks to ECR and CloudWatch over HTTPS"
  security_group_id = aws_security_group.tasks.id
  cidr_ipv4         = "0.0.0.0/0" # pull images from ECR, send logs to CloudWatch
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

# Take over the VPC's default SG and strip all its rules, so nothing can accidentally use it
resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.main.id
}