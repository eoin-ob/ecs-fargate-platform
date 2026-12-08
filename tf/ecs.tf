resource "aws_ecs_cluster" "main" {
  #checkov:skip=CKV_AWS_65:Container Insights is billed per metric; off for the demo
  name = "ecs-demo"

  setting {
    name  = "containerInsights"
    value = "disabled" # billed per metric: off for the demo
  }
}

# = taskdef.json. Note jsonencode(): you write HCL, Terraform produces the JSON ECS expects.
resource "aws_ecs_task_definition" "app" {
  family                   = "ecs-demo"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([{
    name                   = "app"
    image                  = "${aws_ecr_repository.app.repository_url}:${var.image_tag}"
    essential              = true
    portMappings           = [{ containerPort = 8080, protocol = "tcp" }]
    readonlyRootFilesystem = true
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.app.name
        awslogs-region        = var.region
        awslogs-stream-prefix = "app"
      }
    }
  }])
}

resource "aws_ecs_service" "app" {
  #checkov:skip=CKV_AWS_333:Public subnets with no NAT gateway, so tasks need a public IP to reach ECR; SG only allows the ALB
  name            = "ecs-demo-svc"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.app.arn
  desired_count   = 2
  launch_type     = "FARGATE"

  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200
  health_check_grace_period_seconds  = 15

  deployment_circuit_breaker { # what you'd have set up in 4.5
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.tasks.id]
    assign_public_ip = true # no NAT gateway, so tasks need a public IP to reach ECR
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.app.arn
    container_name   = "app" # must match the name in container_definitions
    container_port   = 8080
  }

  # Terraform sets desired_count once, at creation. After that, autoscaling owns it.
  lifecycle {
    ignore_changes = [desired_count, task_definition]
  }

  # The service can't attach to a target group until a listener uses it.
  # Nothing here references the listener, so Terraform can't infer the order: we state it.
  depends_on = [aws_lb_listener.http]
}