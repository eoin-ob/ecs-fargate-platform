resource "aws_lb" "app" {
  #checkov:skip=CKV_AWS_150:Deletion protection would block terraform destroy between demo sessions
  #checkov:skip=CKV_AWS_91:Access logs need an S3 bucket and policy; out of scope for the demo
  #checkov:skip=CKV2_AWS_20:No HTTPS listener to redirect to (no domain/ACM cert); see README trade-offs
  #checkov:skip=CKV2_AWS_28:WAF out of scope for the demo; see README trade-offs
  name                       = "ecs-demo-alb"
  load_balancer_type         = "application"
  security_groups            = [aws_security_group.alb.id]
  subnets                    = aws_subnet.public[*].id
  drop_invalid_header_fields = true # FIX CKV_AWS_131: reject malformed headers (request smuggling)
}

resource "aws_lb_target_group" "app" {
  #checkov:skip=CKV_AWS_378:TLS terminates at the ALB; ALB-to-task traffic stays inside the VPC
  name                 = "ecs-demo-tg"
  port                 = 8080
  protocol             = "HTTP"
  target_type          = "ip" # Fargate / awsvpc
  vpc_id               = aws_vpc.main.id
  deregistration_delay = 10

  health_check {
    path                = "/health"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "http" {
  #checkov:skip=CKV_AWS_2:Demo has no domain or ACM certificate; see README trade-offs
  #checkov:skip=CKV_AWS_103:No TLS listener in the demo, so no TLS policy applies
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}