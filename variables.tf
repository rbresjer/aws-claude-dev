variable "region" {
  description = "AWS region"
  type        = string
  default     = "eu-west-1"
}

variable "instance_type" {
  description = "EC2 instance type (Graviton/ARM)"
  type        = string
  default     = "t4g.large"
}

variable "tailscale_authkey" {
  description = "Reusable Tailscale auth key (tskey-auth-...). Sensitive."
  type        = string
  sensitive   = true
}

variable "tailscale_hostname" {
  description = "Hostname the box registers in the tailnet"
  type        = string
  default     = "claude-dev"
}

variable "root_volume_size_gb" {
  description = "Root EBS volume size (GB)"
  type        = number
  default     = 30
}

variable "data_volume_size_gb" {
  description = "Persistent /data EBS volume size (GB)"
  type        = number
  default     = 50
}

variable "swap_size_gb" {
  description = "Swap file size (GB)"
  type        = number
  default     = 8
}

variable "node_versions" {
  description = "Node major versions to install via nvm"
  type        = list(string)
  default     = ["20", "22", "24"]
}

variable "default_node_version" {
  description = "Default nvm Node version"
  type        = string
  default     = "24"
}

variable "enable_tailscale_direct" {
  description = "Open inbound UDP 41641 for Tailscale direct connections"
  type        = bool
  default     = true
}

variable "enable_ssm_breakglass" {
  description = "Attach an SSM core instance profile for break-glass access"
  type        = bool
  default     = true
}
