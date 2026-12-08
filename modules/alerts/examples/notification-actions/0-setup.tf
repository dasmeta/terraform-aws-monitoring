terraform {
  required_version = ">= 1.3.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.81"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

variable "support_topic_arn" {
  type        = string
  description = "Existing support SNS topic ARN."
}

variable "incident_topic_arn" {
  type        = string
  description = "Existing incident-management SNS topic ARN."
}
