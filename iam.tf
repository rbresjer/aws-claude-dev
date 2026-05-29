data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "instance" {
  count              = var.enable_ssm_breakglass ? 1 : 0
  name               = "claude-dev"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
  tags               = { Name = "claude-dev" }
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  count      = var.enable_ssm_breakglass ? 1 : 0
  role       = aws_iam_role.instance[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "instance" {
  count = var.enable_ssm_breakglass ? 1 : 0
  name  = "claude-dev"
  role  = aws_iam_role.instance[0].name
}
