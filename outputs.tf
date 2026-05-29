output "instance_id" {
  description = "EC2 instance ID"
  value       = aws_instance.claude_dev.id
}

output "availability_zone" {
  description = "AZ of the instance and data volume"
  value       = aws_instance.claude_dev.availability_zone
}

output "tailscale_hostname" {
  description = "Connect with: ssh ubuntu@<hostname> (over Tailscale)"
  value       = var.tailscale_hostname
}

output "data_volume_id" {
  description = "Persistent /data EBS volume ID"
  value       = aws_ebs_volume.data.id
}

output "next_steps" {
  description = "Post-apply manual steps"
  value       = <<-EOT
    1. Wait ~5 min for cloud-init (tail /var/log/claude-bootstrap.log via SSM if needed).
    2. ssh ubuntu@${var.tailscale_hostname}    (or: mosh ubuntu@${var.tailscale_hostname})
    3. One-time logins:
       - Claude: claude  ->  /login  (open URL on laptop, paste code)
       - AWS:    scp ~/.aws/config ubuntu@${var.tailscale_hostname}:~/.aws/config ; aws sso login
       - GitHub: gh auth login
       - MCP:    scp ~/.claude.json ubuntu@${var.tailscale_hostname}:/data/.claude.json
    4. Work: tmux new -s dev -> claude -> /remote-control -> continue on phone.
  EOT
}
