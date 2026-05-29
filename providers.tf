provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "claude-dev"
      ManagedBy = "terraform"
    }
  }
}
