resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/ecs-demo"
  retention_in_days = 3
}