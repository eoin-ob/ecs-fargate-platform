variable "region" {
  type    = string
  default = "eu-west-1"
}

variable "image_tag" {
  description = "Which image tag the task definition runs"
  type        = string
  default     = "v1"
}

variable "github_oidc_subject_prefix" {
  description = "GitHub OIDC sub prefix, including immutable owner and repo IDs (from: gh api repos/OWNER/REPO/actions/oidc/customization/sub)"
  type        = string
  default     = "repo:eoin-ob@94579194/ecs-fargate-platform@1488406215"
}

variable "alarm_email" {
  description = "Where CloudWatch alarm notifications go"
  type        = string
}