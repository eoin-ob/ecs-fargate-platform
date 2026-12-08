resource "aws_ecr_repository" "app" {
  name                 = "ecs-demo"
  image_tag_mutability = "IMMUTABLE" # = --image-tag-mutability IMMUTABLE
  force_delete         = true        # lets `terraform destroy` remove the repo even with images in it

  image_scanning_configuration { # = --image-scanning-configuration scanOnPush=true
    scan_on_push = true
  }
}