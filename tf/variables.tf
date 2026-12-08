variable "region" {
  type    = string
  default = "eu-west-1"
}

variable "image_tag" {
  description = "Which image tag the task definition runs"
  type        = string
  default     = "v1"
}

variable "github_repo" {
  description = "owner/name of the repo allowed to deploy"
  type        = string
  default     = "eoin-ob/ecs-fargate-platform"
}