terraform {
  required_version = ">= 1.6"

  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
  }

  # Remote state: after running ./bootstrap once, copy backend.tf.example to
  # backend.tf, fill in the bucket name and run `terraform init -migrate-state`.
}

provider "aws" {
  region = var.region

  # Applied to every taggable resource so cost and ownership are traceable.
  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}
