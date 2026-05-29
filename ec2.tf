locals {
  user_data = templatefile("${path.module}/cloud-init.yaml.tftpl", {
    tailscale_authkey    = var.tailscale_authkey
    tailscale_hostname   = var.tailscale_hostname
    node_versions        = join(" ", var.node_versions)
    default_node_version = var.default_node_version
    swap_size_gb         = var.swap_size_gb
    bootstrap_b64        = filebase64("${path.module}/scripts/bootstrap.sh")
  })
}

resource "aws_ebs_volume" "data" {
  availability_zone = aws_subnet.public.availability_zone
  size              = var.data_volume_size_gb
  type              = "gp3"
  encrypted         = true

  tags = { Name = "claude-dev-data" }

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_instance" "claude_dev" {
  ami                    = data.aws_ssm_parameter.ubuntu_2604_arm64.value
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.instance.id]
  iam_instance_profile   = var.enable_ssm_breakglass ? aws_iam_instance_profile.instance[0].name : null
  user_data              = local.user_data

  # Recreate the instance when user_data (cloud-init / bootstrap) changes, so the
  # new bootstrap actually runs. Default is false (silent no-op on user_data drift).
  user_data_replace_on_change = true

  root_block_device {
    volume_type = "gp3"
    volume_size = var.root_volume_size_gb
    encrypted   = true
  }

  metadata_options {
    http_tokens                 = "required" # IMDSv2 only
    http_endpoint               = "enabled"
    http_put_response_hop_limit = 1
  }

  tags = { Name = "claude-dev" }
}

resource "aws_volume_attachment" "data" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.data.id
  instance_id = aws_instance.claude_dev.id
}
