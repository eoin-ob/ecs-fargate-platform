resource "aws_ecr_repository" "app" {
  #checkov:skip=CKV_AWS_136:Encrypted with AWS-managed AES256; a customer-managed KMS key isn't needed for the demo
  name                 = "ecs-demo"
  image_tag_mutability = "IMMUTABLE" # = --image-tag-mutability IMMUTABLE
  force_delete         = true        # lets `terraform destroy` remove the repo even with images in it

  image_scanning_configuration { # = --image-scanning-configuration scanOnPush=true
    scan_on_push = true
  }
}