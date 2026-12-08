resource "aws_lb" "app" {
  name               = "ecs-demo-alb"
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = aws_subnet.public[*].id # "splat": every subnet's id, as a list
}

resource "aws_lb_target_group" "app" {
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
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}