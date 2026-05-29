# claude-dev

A Terraform-managed, always-on Graviton EC2 box used as a remote Claude Code
development environment. SSH in over Tailscale, start a `claude` session in
`tmux`, enable `/remote-control`, then close your laptop and keep working from
the Claude mobile app.

## Current deployment

- **AWS account:** your non-prod account (SSO profile of your choice)
- **Region:** `eu-west-1`
- **Instance:** `t4g.large` (Graviton / arm64), Ubuntu 26.04 LTS (Resolute Raccoon)
- **Tailnet hostname:** `claude-dev`
- **Storage:** 30 GB root + 50 GB persistent `/data` (gp3, encrypted) + 8 GB swap
- **Network:** dedicated VPC, public subnet, no NAT, security group egress-only +
  UDP 41641 in for Tailscale direct
- **Cost:** ~$65/mo always-on (compute ~$55 + EBS ~$7 + public IPv4 ~$3.6)

## Prerequisites (for any rebuild)

- AWS SSO access to a non-prod account. Double-check the profile before applying — never deploy this into a production account.
- A Tailscale account, and a **reusable** auth key from
  <https://login.tailscale.com/admin/settings/keys> (leave _Ephemeral_ off).
- Tailscale installed and signed into the same tailnet on your laptop and phone.
- A Claude Pro / Max / Team / Enterprise subscription (Remote Control requires it).
- `terraform` ≥ 1.6 and `aws` CLI installed locally.

## Deploy from scratch

Whether you're rebuilding from a clean slate or spinning up a second box.

```bash
# 1. Always export the right profile FIRST. Confirm before continuing.
export AWS_PROFILE=<your-non-prod-profile>
aws sts get-caller-identity            # confirm account ID is the non-prod one

# 2. Provide the Tailscale authkey (terraform.tfvars is gitignored).
cp terraform.tfvars.example terraform.tfvars
$EDITOR terraform.tfvars               # set tailscale_authkey = "tskey-auth-..."

# 3. Init + plan + apply.
terraform init
terraform plan -out tfplan             # expect: 12 to add, AMI resolves
terraform apply tfplan                 # ~1-2 min for AWS resources

# 4. Wait ~5-7 min for cloud-init. Either:
#    - Watch Tailscale admin console for "claude-dev" to come online, or
#    - Tail the log via SSM:
INSTANCE_ID=$(terraform output -raw instance_id)
aws ssm start-session --target "$INSTANCE_ID"
# inside the SSM shell:
sudo tail -f /var/log/claude-bootstrap.log   # look for "BOOTSTRAP COMPLETE"
```

After `BOOTSTRAP COMPLETE`, one-time logins on the box:

```bash
ssh ubuntu@claude-dev                                       # over Tailscale

# Claude:
claude                                                      # then /login
                                                            # opens URL — open on laptop, paste code

# AWS (copies SSO profile defs from your laptop; no secrets in the file):
scp ~/.aws/config ubuntu@claude-dev:~/.aws/config
aws sso login                                               # device flow on box

# GitHub:
gh auth login                                               # device flow

# MCP servers + project trust (only if you want your local MCP set on the box):
scp ~/.claude.json ubuntu@claude-dev:/data/.claude.json

# Google Cloud (only if you actually use it):
gcloud auth login --no-launch-browser
gcloud auth application-default login --no-launch-browser
```

## Daily usage

### Connect

```bash
ssh ubuntu@claude-dev          # or: mosh ubuntu@claude-dev (roam-proof shell)
```

### Work, then continue from your phone

```bash
tmux new -s dev                # detach: Ctrl-b d ; reattach: tmux attach -t dev
claude
# inside claude:
/remote-control                # session registers with Anthropic
```

Open the Claude mobile app → **Code** tab → `claude-dev`. You can now close your
laptop; tmux keeps the `claude` process alive on the box, and the Remote Control
session stays up.

### Dev servers reachable from laptop and phone

Bind to all interfaces so Tailscale can reach them:

| Stack   | Command                                                          |
| ------- | ---------------------------------------------------------------- |
| Vite    | `npm run dev -- --host 0.0.0.0` (or `vite --host`)               |
| Laravel | `php artisan serve --host=0.0.0.0` or `./vendor/bin/sail up`     |
| Other   | bind the server to `0.0.0.0`; default `localhost` is unreachable |

Then open from laptop: `http://claude-dev:5173`.

**From the phone** (iOS MagicDNS is flaky over mobile browsers) use the
explicit Tailscale IP instead:

```bash
ssh ubuntu@claude-dev tailscale ip -4      # e.g. 100.112.214.41
# phone browser: http://100.112.214.41:5173
```

Or the full FQDN `http://claude-dev.<your-tailnet>.ts.net:5173`.

### Per-project Node version

`nvm` is installed with Node 20, 22, and 24 (default 24). In each project:

```bash
nvm use                        # picks up .nvmrc if present
```

`pnpm` and `yarn` come from `corepack` — projects' `packageManager` field
auto-activates.

## Persistence — what survives instance replacement

Everything under `/data` survives — that volume has `prevent_destroy = true`.
The instance and root volume are replaced whenever `user_data` (cloud-init or
bootstrap) changes, because of `user_data_replace_on_change = true`. Plan ahead:

| Path                                  | Survives replacement? | Notes                                  |
| ------------------------------------- | --------------------- | -------------------------------------- |
| `/data/**` (code, config)             | ✅                    | Encrypted gp3 EBS, prevent_destroy     |
| `/data/.claude/`                      | ✅                    | All Claude state (`CLAUDE_CONFIG_DIR`) |
| `/data/.claude.json`                  | ✅                    | MCP server defs, project trust         |
| Installed apt packages                | ❌                    | Reinstalled by bootstrap               |
| `~/.nvm`, npm globals                 | ❌                    | Reinstalled by bootstrap               |
| `~/.aws/config`, `~/.ssh/known_hosts` | ❌                    | Re-scp / regenerate after replacement  |
| Cloud-init logs                       | ❌                    | New instance, new logs                 |

If you want anything outside `/data` to survive, symlink it into `/data` (the
bootstrap already does this for `~/.claude` and `~/.claude.json`).

## Updating the environment

### Changing tooling, packages, or anything in `scripts/bootstrap.sh`

`user_data_replace_on_change = true` means any change to `bootstrap.sh` or
`cloud-init.yaml.tftpl` forces a new instance. `/data` survives. Procedure:

```bash
export AWS_PROFILE=<your-non-prod-profile>
# edit scripts/bootstrap.sh ...
terraform fmt && terraform validate
terraform plan -out tfplan       # expect: 1 replace (instance) + 1 replace (attachment)
terraform apply tfplan
# wait ~5-7 min for re-bootstrap; tail SSM log as in "Deploy from scratch"
```

### Changing variables only (e.g. `enable_tailscale_direct`)

Pure attribute changes don't replace the instance — apply normally.

### Tailscale auth key

The authkey is only used at first boot to join the tailnet. After that the
machine has its own node key. Rotating the authkey in `terraform.tfvars` does
not affect the running box. Replacement bootstraps use the new key.

## Destroying the environment

The data volume is guarded by `prevent_destroy = true`. To do a real teardown:

```bash
# 1. Temporarily flip prevent_destroy off in ec2.tf (aws_ebs_volume.data lifecycle).
$EDITOR ec2.tf                   # prevent_destroy = false
terraform destroy
$EDITOR ec2.tf                   # revert to prevent_destroy = true
git checkout -- ec2.tf           # if you didn't commit the flip
```

Tailscale: also remove the `claude-dev` node from the admin console afterwards
(it stays as offline otherwise).

## Troubleshooting

### Box not reachable / not on Tailscale

cloud-init is still running, or bootstrap failed.

```bash
export AWS_PROFILE=<your-non-prod-profile>
INSTANCE_ID=$(terraform output -raw instance_id)

# Quick status via SSM (no shell):
CMD=$(aws ssm send-command --instance-ids "$INSTANCE_ID" --region eu-west-1 \
  --document-name AWS-RunShellScript \
  --parameters 'commands=["cloud-init status --long","tail -n 50 /var/log/claude-bootstrap.log"]' \
  --query 'Command.CommandId' --output text)
sleep 4
aws ssm get-command-invocation --command-id "$CMD" --instance-id "$INSTANCE_ID" \
  --region eu-west-1 --query StandardOutputContent --output text

# Or interactive break-glass shell (the IAM SSM core role is attached):
aws ssm start-session --target "$INSTANCE_ID"
sudo tail -f /var/log/claude-bootstrap.log
```

### `mosh` fails with "locale … LC_CTYPE=UTF-8 … US-ASCII"

macOS Terminal/iTerm sends `LC_CTYPE=UTF-8`, which isn't a valid locale name on
Linux (`UTF-8` is an encoding, not a locale). `mosh-server` rejects it. Fix on
the **client** side:

```bash
LC_CTYPE=C.UTF-8 mosh ubuntu@claude-dev          # one-shot
```

Permanent: either add `export LC_CTYPE=C.UTF-8` to your `~/.zshrc`, or uncheck
"Set locale environment variables on startup" in Terminal.app → Settings →
Profiles → _Advanced_ (iTerm2: Profiles → _Terminal_). Plain `ssh` is unaffected.

### Console (browser) access

EC2 console → instance → **Connect** → _Session Manager_ tab. No SSH key, no
Tailscale needed. Works because `enable_ssm_breakglass = true`.

### Re-running bootstrap on the same instance

cloud-init only runs `runcmd` once per instance. To re-run manually after
fixing something at runtime:

```bash
sudo bash /opt/bootstrap.sh
```

For a true "fresh boot" re-run, replace the instance: change anything in
`bootstrap.sh` (even a comment), `terraform apply`. `user_data_replace_on_change`
triggers a clean recreate.

## Tools installed

| Tool                                                             | Source                                                                                      |
| ---------------------------------------------------------------- | ------------------------------------------------------------------------------------------- |
| Node 20 / 22 / 24                                                | `nvm` (per-`ubuntu` user; default 24)                                                       |
| `pnpm`, `yarn`                                                   | `corepack` (activates per-project `packageManager`)                                         |
| `npm` globals                                                    | `@anthropic-ai/claude-code`, `typescript`                                                   |
| PHP 8.5 + extensions                                             | Ubuntu 26.04 main (`php8.5-{cli,mbstring,xml,curl,zip,bcmath,intl,mysql,pgsql,gd,sqlite3}`) |
| Composer                                                         | `getcomposer.org` installer                                                                 |
| Docker (CE)                                                      | `download.docker.com` repo (arm64, daemon log rotation on)                                  |
| AWS CLI v2                                                       | `awscli.amazonaws.com` (arm64 installer)                                                    |
| Google Cloud CLI                                                 | `packages.cloud.google.com`                                                                 |
| GitHub CLI (`gh`)                                                | `cli.github.com` apt repo                                                                   |
| Terraform                                                        | `apt.releases.hashicorp.com` (pinned to **noble** suite — no resolute pocket yet)           |
| `mosh`, `tmux`, `git`, build tools, `jq`, mysql/postgres clients | apt main                                                                                    |
| Tailscale                                                        | `tailscale.com/install.sh`                                                                  |

Stable paths the system relies on: `/usr/local/bin/{node,npm,npx,claude,pnpm,yarn,corepack,tsc}`.

## Known caveats (deliberate; revisit later)

- **PHP 8.5, not 8.4** — the ondrej PPA had no `resolute` suite at 26.04 GA,
  and the `noble` pocket conflicts with resolute lib versions. 26.04 main ships
  PHP 8.5, which satisfies Laravel ^8.1/^8.2 just as well. If a project demands
  8.4: re-add ondrej once they publish resolute and pin the install.
- **HashiCorp apt pinned to `noble`** — same reason; harmless, `terraform`
  package is version-stable.
- **iOS Tailscale MagicDNS** — mobile browsers often can't resolve `claude-dev`;
  use the `100.x` IP or full `.ts.net` FQDN.
- **arm64-only Docker images** — swap amd64-only images, e.g.
  `mysql/mysql-server:8.0` → `mysql:8.0` or `mariadb`, MailHog → `axllent/mailpit`.
- **Caveman / global Claude config seeding** — intentionally deferred for now.
  Clean Claude install. Add config to `/data/.claude` later if wanted.
- **No `/data` backups** — the volume is encrypted and prevent-destroyed, but a
  separate AZ event could still lose it. Snapshots TBD.

## File map

```
versions.tf              terraform + provider version constraints
providers.tf             aws provider (region, default_tags)
variables.tf             all input variables
data.tf                  Ubuntu 26.04 arm64 AMI + AZ data sources
vpc.tf                   VPC, subnet, IGW, route table, security group
iam.tf                   SSM break-glass role + instance profile
ec2.tf                   data EBS volume + instance + attachment + user_data wiring
outputs.tf               instance_id, AZ, hostname, next_steps
cloud-init.yaml.tftpl    cloud-config: env file + bootstrap (b64) + runcmd
scripts/bootstrap.sh     idempotent install script run once per instance boot

terraform.tfvars.example sample vars (no secrets)
terraform.tfvars         your tailscale_authkey (gitignored)
```
