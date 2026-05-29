# Latest Canonical Ubuntu 26.04 LTS arm64 AMI, published as an SSM public parameter.
data "aws_ssm_parameter" "ubuntu_2604_arm64" {
  name = "/aws/service/canonical/ubuntu/server/26.04/stable/current/arm64/hvm/ebs-gp3/ami-id"
}

data "aws_availability_zones" "available" {
  state = "available"
}
