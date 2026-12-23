# Looks up the AZs in this region so the names aren't hardcoded.
data "aws_availability_zones" "available" {}

# Network: VPC, subnets, route tables, internet gateway and NAT gateway.
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 5.0"

  name = "${var.project}-vpc"
  cidr = var.vpc_cidr # the VPC's whole private IP range (~65k addresses)

  # Two AZs so the cluster survives one going down.
  azs = [
    data.aws_availability_zones.available.names[0],
    data.aws_availability_zones.available.names[1],
  ]

  # One subnet per AZ. Private: worker nodes live here, no direct inbound internet.
  private_subnets = ["10.0.1.0/24", "10.0.2.0/24"]
  # Public: route to the Internet Gateway; later used for load balancers (ALB) and the NAT.
  public_subnets = ["10.0.101.0/24", "10.0.102.0/24"]

  # NAT Gateway lets private nodes reach out (pull images, updates) without being reachable.
  enable_nat_gateway = true
  # One shared NAT instead of one per AZ: cheaper, but not highly available. Bills hourly.
  single_nat_gateway = true
}

# Kubernetes cluster, plus the IAM roles, security groups and worker nodes it needs.
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 20.0"

  cluster_name    = var.project
  cluster_version = var.cluster_version # Kubernetes version; EKS retires old versions, so check it's supported

  # Reference to module outputs -> implicit dependency: the VPC is created first.
  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets # nodes and the cluster network interfaces go in private subnets

  # Lets you run kubectl from your laptop. Open to the internet; restrict for real use.
  cluster_endpoint_public_access = true
  # Gives the IAM user that runs terraform apply admin rights inside the cluster.
  enable_cluster_creator_admin_permissions = true

  # Managed node group: AWS provisions and updates the EC2 worker nodes for you.
  eks_managed_node_groups = {
    default = {
      instance_types = var.node_instance_types # small and cheap; limited pods per node
      min_size       = 1                       # autoscaling floor
      max_size       = 3                       # autoscaling ceiling
      desired_size   = 2                       # starts with 2 nodes
    }
  }
}

