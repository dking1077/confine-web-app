variable "region" {
  description = "AWS region for all resources."
  type        = string
  default     = "eu-north-1"
}

variable "project" {
  description = "Name prefix for resources; also the EKS cluster name."
  type        = string
  default     = "confine"
}

variable "environment" {
  description = "Environment label used in tags (dev, staging, prod)."
  type        = string
  default     = "dev"
}

variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "cluster_version" {
  description = "EKS Kubernetes version; check it is still supported."
  type        = string
  default     = "1.31"
}

variable "node_instance_types" {
  type    = list(string)
  default = ["t3.small"]
}

variable "k8s_namespace" {
  description = "Namespace the app runs in; IRSA trust is scoped to it."
  type        = string
  default     = "default"
}

variable "k8s_service_account" {
  description = "Service account used by the web and worker pods."
  type        = string
  default     = "confine-app"
}

# --- Data layer ---
variable "db_instance_class" {
  type    = string
  default = "db.t4g.micro"
}

variable "db_allocated_storage" {
  description = "Initial storage in GiB; autoscales up to db_max_allocated_storage."
  type        = number
  default     = 20
}

variable "db_max_allocated_storage" {
  type    = number
  default = 50
}

variable "db_multi_az" {
  description = "Standby replica in a second AZ. Doubles cost; enable for prod."
  type        = bool
  default     = false
}

variable "db_deletion_protection" {
  description = "Set false to allow `terraform destroy` on a throwaway environment."
  type        = bool
  default     = true
}

variable "redis_node_type" {
  type    = string
  default = "cache.t4g.micro"
}

# --- CI/CD ---
variable "github_repository" {
  description = "owner/repo allowed to assume the CI role via OIDC."
  type        = string
  default     = "DKing1077/confine-web-app"
}

variable "github_branches" {
  description = "Branches whose workflows may push images."
  type        = list(string)
  default     = ["main"]
}

# --- Cost guardrail ---
variable "monthly_budget_usd" {
  type    = number
  default = 100
}

variable "budget_alert_email" {
  description = "Email for budget alerts. Leave empty to skip creating the budget."
  type        = string
  default     = ""
}
