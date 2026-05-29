#!/usr/bin/env bash
set -euxo pipefail
exec > >(tee -a /var/log/claude-bootstrap.log) 2>&1
chmod 600 /var/log/claude-bootstrap.log 2>/dev/null || true

# cloud-init runs runcmd without HOME set; Composer's installer requires it.
export HOME="${HOME:-/root}"

USER=ubuntu
USER_HOME=/home/ubuntu
DATA_DIR=/data
CLAUDE_DIR="$DATA_DIR/.claude"

set +x
# shellcheck disable=SC1091
source /etc/claude-box.env   # TAILSCALE_AUTHKEY, TAILSCALE_HOSTNAME, NODE_VERSIONS, DEFAULT_NODE, SWAP_SIZE_GB
set -x

export DEBIAN_FRONTEND=noninteractive
echo 'Acquire::Retries "3";' > /etc/apt/apt.conf.d/80-retries

### 1. Mount /data (wait for the attached EBS volume; format ext4 if blank) ###
ROOTPART=$(findmnt -no SOURCE /)
ROOTDISK=$(lsblk -no PKNAME "$ROOTPART")
DATADISK=""
for _ in $(seq 1 60); do
  # Single awk picks the first non-root disk and exits. `|| true` shields the
  # assignment from SIGPIPE/pipefail when awk exits before lsblk finishes.
  DATADISK=$(lsblk -dno NAME,TYPE | awk -v root="$ROOTDISK" '$2=="disk" && $1!=root {print $1; exit}') || true
  [ -n "$DATADISK" ] && [ -b "/dev/$DATADISK" ] && break
  DATADISK=""
  sleep 5
done
[ -n "$DATADISK" ] || { echo "FATAL: data volume never attached"; exit 1; }
DATADEV="/dev/$DATADISK"
if ! blkid "$DATADEV"; then
  mkfs.ext4 -L claudedata "$DATADEV"
fi
mkdir -p "$DATA_DIR"
grep -q 'LABEL=claudedata' /etc/fstab || echo "LABEL=claudedata $DATA_DIR ext4 defaults,nofail 0 2" >> /etc/fstab
mount -a
mountpoint -q "$DATA_DIR" || { echo "FATAL: /data not mounted"; exit 1; }

### 2. Swap ###
if [ ! -f /swapfile ]; then
  fallocate -l "${SWAP_SIZE_GB}G" /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

### 3. Base packages ###
apt-get update
apt-get install -y git curl build-essential tmux mosh unzip jq ca-certificates \
  gnupg lsb-release software-properties-common python3 mariadb-client postgresql-client

### 4. PHP 8.5 (native, from 26.04 main) + extensions + Composer ###
# 26.04 ships PHP 8.5 in main. ondrej/php has no "resolute" pocket yet, and noble
# packages don't satisfy resolute lib versions (libxml2/libzip4t64 mismatch). Use
# the native 8.5 — satisfies Laravel ^8.1/^8.2 constraints. Switch to ondrej for
# 8.4 once they publish resolute, if a project demands it.
apt-get install -y php8.5-cli php8.5-mbstring php8.5-xml php8.5-curl php8.5-zip \
  php8.5-bcmath php8.5-intl php8.5-mysql php8.5-pgsql php8.5-gd php8.5-sqlite3
curl -sS https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer

### 5. Docker + log rotation ###
install -m0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
chmod a+r /etc/apt/keyrings/docker.gpg
CODENAME=$(. /etc/os-release && echo "$VERSION_CODENAME")
echo "deb [arch=arm64 signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $CODENAME stable" > /etc/apt/sources.list.d/docker.list
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
usermod -aG docker "$USER"
mkdir -p /etc/docker
cat > /etc/docker/daemon.json <<'EOF'
{ "log-driver": "json-file", "log-opts": { "max-size": "10m", "max-file": "3" } }
EOF
systemctl restart docker

### 6. AWS CLI v2 (arm64) ###
curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-aarch64.zip" -o /tmp/awscliv2.zip
unzip -q /tmp/awscliv2.zip -d /tmp
/tmp/aws/install --update

### 7. Google Cloud CLI ###
echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" > /etc/apt/sources.list.d/google-cloud-sdk.list
curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg | gpg --dearmor -o /usr/share/keyrings/cloud.google.gpg
apt-get update
apt-get install -y google-cloud-cli

### 8. GitHub CLI ###
curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg | dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg
chmod go+r /usr/share/keyrings/githubcli-archive-keyring.gpg
echo "deb [arch=arm64 signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" > /etc/apt/sources.list.d/github-cli.list
apt-get update
apt-get install -y gh

### 9. Terraform (arm64) ###
# HashiCorp's apt repo has no "resolute" (26.04) suite yet; pin to "noble" (24.04),
# which is fully compatible. Revisit once apt.releases.hashicorp.com adds resolute.
curl -fsSL https://apt.releases.hashicorp.com/gpg | gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
echo "deb [arch=arm64 signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com noble main" > /etc/apt/sources.list.d/hashicorp.list
apt-get update
apt-get install -y terraform

### 10. nvm + Node (multiple) + corepack/pnpm + npm globals (as ubuntu) ###
sudo -u "$USER" -H bash <<NVM
set -eux
export NVM_DIR="\$HOME/.nvm"
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.1/install.sh | bash
. "\$NVM_DIR/nvm.sh"
for v in ${NODE_VERSIONS}; do nvm install "\$v"; done
nvm alias default ${DEFAULT_NODE}
nvm use default
corepack enable
corepack prepare pnpm@latest --activate
npm install -g @anthropic-ai/claude-code typescript
NVM

# Stable symlinks so tools find node + claude regardless of nvm paths
DEFAULT_NODE_BIN=$(sudo -u "$USER" -H bash -lc '. ~/.nvm/nvm.sh; nvm which default')
DEFAULT_BIN_DIR=$(dirname "$DEFAULT_NODE_BIN")
ln -sf "$DEFAULT_NODE_BIN" /usr/local/bin/node
ln -sf "$DEFAULT_BIN_DIR/npm" /usr/local/bin/npm
ln -sf "$DEFAULT_BIN_DIR/npx" /usr/local/bin/npx
for b in pnpm pnpx yarn corepack tsc claude; do
  [ -e "$DEFAULT_BIN_DIR/$b" ] && ln -sf "$DEFAULT_BIN_DIR/$b" "/usr/local/bin/$b"
done

### 11. Persist Claude state on /data (no config seeding for now) ###
mkdir -p "$CLAUDE_DIR"
touch "$DATA_DIR/.claude.json"
chown -R "$USER:$USER" "$DATA_DIR"
echo 'export CLAUDE_CONFIG_DIR=/data/.claude' > /etc/profile.d/claude.sh
sudo -u "$USER" ln -sfn /data/.claude "$USER_HOME/.claude"
sudo -u "$USER" ln -sfn /data/.claude.json "$USER_HOME/.claude.json"

### 12. System hygiene: no auto-reboot, journald cap ###
echo 'Unattended-Upgrade::Automatic-Reboot "false";' > /etc/apt/apt.conf.d/99-no-auto-reboot
mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=500M\n' > /etc/systemd/journald.conf.d/size.conf
systemctl restart systemd-journald

### 13. Tailscale ###
curl -fsSL https://tailscale.com/install.sh | sh
set +x
tailscale up --authkey="$TAILSCALE_AUTHKEY" --ssh --hostname="$TAILSCALE_HOSTNAME"
set -x

echo "BOOTSTRAP COMPLETE"
