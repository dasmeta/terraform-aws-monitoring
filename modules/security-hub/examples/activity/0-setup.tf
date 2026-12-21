terraform {
  required_version = "~> 1.3"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.99, < 7.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

variable "aws_region" {
  type        = string
  description = "AWS Region with Security Hub enabled, an active CloudTrail trail and both SNS topics."
}

variable "activity_topic_arn" {
  type        = string
  description = "Existing standard SNS topic for immediate alerts and the daily summary in this account and Region."
}

variable "failure_topic_arn" {
  type        = string
  description = "Separate monitored standard SNS topic for delivery failures in this account and Region."
}
