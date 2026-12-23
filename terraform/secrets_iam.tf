data "aws_caller_identity" "current" {}

# Container for the third-party keys and JWT secret. Terraform creates only the
# empty secret; set the value out-of-band so it never lands in state:
#   aws secretsmanager put-secret-value --secret-id confine/app --secret-string file://secrets.json
resource "aws_secretsmanager_secret" "app" {
  name                    = "${var.project}/app"
  description             = "MusixMatch, OpenRouter, JWT and Sentry credentials"
  recovery_window_in_days = 7
}

# IRSA: lets the pods' Kubernetes service account assume an IAM role through the
# cluster's OIDC provider, instead of sharing the node's instance role.
data "aws_iam_policy_document" "app_assume" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [module.eks.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${module.eks.oidc_provider}:sub"
      values   = ["system:serviceaccount:${var.k8s_namespace}:${var.k8s_service_account}"]
    }

    condition {
      test     = "StringEquals"
      variable = "${module.eks.oidc_provider}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "app" {
  name               = "${var.project}-app"
  assume_role_policy = data.aws_iam_policy_document.app_assume.json
}

# Least privilege: read exactly the two secrets the app needs.
data "aws_iam_policy_document" "app_secrets" {
  statement {
    actions = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [
      aws_secretsmanager_secret.app.arn,
      aws_db_instance.postgres.master_user_secret[0].secret_arn,
    ]
  }
}

resource "aws_iam_role_policy" "app_secrets" {
  name   = "read-app-secrets"
  role   = aws_iam_role.app.id
  policy = data.aws_iam_policy_document.app_secrets.json
}
