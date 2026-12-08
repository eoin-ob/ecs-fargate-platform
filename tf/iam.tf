# = ecs-tasks-trust.json, written as HCL
data "aws_iam_policy_document" "ecs_tasks_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# = aws iam create-role --assume-role-policy-document file://ecs-tasks-trust.json
resource "aws_iam_role" "execution" {
  name               = "ecs-demo-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

# Execution Policy, allows the task to pull images and send logs etc
resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# Task role: what your *app code* may do to AWS Resources
resource "aws_iam_role" "task" {
  name               = "ecs-demo-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}