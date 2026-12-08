resource "aws_cloudwatch_log_group" "app" {
  #checkov:skip=CKV_AWS_338:3-day retention keeps demo costs down
  #checkov:skip=CKV_AWS_158:Encrypted by CloudWatch by default; a customer-managed KMS key isn't needed for the demo
  name              = "/ecs/ecs-demo"
  retention_in_days = 3
}