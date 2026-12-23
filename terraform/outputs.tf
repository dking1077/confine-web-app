output "cluster_name" {
  description = "Use with: aws eks update-kubeconfig --name <value> --region <region>"
  value       = module.eks.cluster_name
}

output "ecr_repository_url" {
  value = aws_ecr_repository.app.repository_url
}

output "github_ci_role_arn" {
  description = "Set as the AWS_ROLE_ARN variable (image push and EKS deploy) in the GitHub repo."
  value       = aws_iam_role.github_ci.arn
}

output "app_role_arn" {
  description = "Annotate the confine-app service account: eks.amazonaws.com/role-arn"
  value       = aws_iam_role.app.arn
}

output "db_endpoint" {
  value = aws_db_instance.postgres.address
}

output "db_master_secret_arn" {
  value = aws_db_instance.postgres.master_user_secret[0].secret_arn
}

output "redis_endpoint" {
  value = aws_elasticache_replication_group.redis.primary_endpoint_address
}

output "app_secret_arn" {
  value = aws_secretsmanager_secret.app.arn
}

output "github_plan_role_arn" {
  description = "Set as the AWS_PLAN_ROLE_ARN variable in the GitHub repo."
  value       = aws_iam_role.github_plan.arn
}

output "github_apply_role_arn" {
  description = "Set as the AWS_APPLY_ROLE_ARN variable in the GitHub repo."
  value       = aws_iam_role.github_apply.arn
}
