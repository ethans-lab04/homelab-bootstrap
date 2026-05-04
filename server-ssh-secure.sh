#!/usr/bin/env bash
set -euo pipefail

# ----------------------------
# AUTO-DETECT USER
# ----------------------------
ADMIN_USER="$(logname)"
SSH_PORT="22"

echo "[+] Detected admin user: $ADMIN_USER"

# ----------------------------
# ROOT CHECK
# ----------------------------
if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run with sudo."
  exit 1
fi

echo "[+] Updating system..."
apt update -y
apt install -y ufw fail2ban unattended-upgrades openssh-server

# ----------------------------
# ENSURE USER EXISTS
# ----------------------------
if id "$ADMIN_USER" >/dev/null 2>&1; then
  echo "[+] User exists: $ADMIN_USER"
else
  echo "[+] Creating user: $ADMIN_USER"
  adduser --disabled-password --gecos "" "$ADMIN_USER"
fi

usermod -aG sudo "$ADMIN_USER"

# ----------------------------
# SSH DIRECTORY SETUP
# ----------------------------
USER_HOME="$(eval echo "~$ADMIN_USER")"
install -d -m 0700 -o "$ADMIN_USER" -g "$ADMIN_USER" "$USER_HOME/.ssh"

AUTH_KEYS="$USER_HOME/.ssh/authorized_keys"
touch "$AUTH_KEYS"
chmod 600 "$AUTH_KEYS"
chown "$ADMIN_USER:$ADMIN_USER" "$AUTH_KEYS"

# ----------------------------
# INTERACTIVE KEY INPUT
# ----------------------------
echo ""
echo "========================================"
echo "[!] Paste your SSH PUBLIC key below"
echo "[!] Press ENTER, then CTRL+D when done"
echo "========================================"
echo ""

cat >> "$AUTH_KEYS"

# ----------------------------
# VERIFY KEY EXISTS
# ----------------------------
if [[ ! -s "$AUTH_KEYS" ]]; then
  echo "[!] No key detected. Aborting."
  exit 1
fi

echo "[✓] SSH key installed."

# ----------------------------
# SAFETY CHECKPOINT
# ----------------------------
echo ""
echo "========================================"
echo "[!] TEST LOGIN NOW IN NEW TERMINAL:"
echo ""
echo "    ssh $ADMIN_USER@<server-ip>"
echo ""
echo "[!] If login does NOT work, DO NOT CONTINUE"
echo "========================================"
echo ""

read -p "Type YES to enforce key-only SSH: " CONFIRM

if [[ "$CONFIRM" != "YES" ]]; then
  echo "[!] Aborting to prevent lockout."
  exit 1
fi

# ----------------------------
# SSH HARDENING (STRICT)
# ----------------------------
SSHD_CFG="/etc/ssh/sshd_config"
cp -a "$SSHD_CFG" "${SSHD_CFG}.bak"

# Core
sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin no/' "$SSHD_CFG"
sed -i 's/^#\?PubkeyAuthentication.*/PubkeyAuthentication yes/' "$SSHD_CFG"

# 🔒 Disable ALL password methods
sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication no/' "$SSHD_CFG"
sed -i 's/^#\?KbdInteractiveAuthentication.*/KbdInteractiveAuthentication no/' "$SSHD_CFG"
sed -i 's/^#\?ChallengeResponseAuthentication.*/ChallengeResponseAuthentication no/' "$SSHD_CFG"
sed -i 's/^#\?UsePAM.*/UsePAM no/' "$SSHD_CFG"

# Force key-only
sed -i '/^AuthenticationMethods/d' "$SSHD_CFG"
echo "AuthenticationMethods publickey" >> "$SSHD_CFG"

# Restrict users
sed -i '/^AllowUsers/d' "$SSHD_CFG"
echo "AllowUsers $ADMIN_USER" >> "$SSHD_CFG"

# Extra hardening
echo "MaxAuthTries 3" >> "$SSHD_CFG"
echo "LoginGraceTime 30" >> "$SSHD_CFG"

echo "[+] Validating SSH config..."
sshd -t

echo "[+] Restarting SSH..."
systemctl restart ssh

# ----------------------------
# FIREWALL
# ----------------------------
echo "[+] Configuring firewall..."
ufw --force reset
ufw default deny incoming
ufw default allow outgoing
ufw allow ${SSH_PORT}/tcp
ufw --force enable

# ----------------------------
# FAIL2BAN
# ----------------------------
echo "[+] Enabling Fail2ban..."
systemctl enable --now fail2ban

# ----------------------------
# AUTO-UPDATES
# ----------------------------
echo "[+] Enabling automatic updates..."
dpkg-reconfigure -f noninteractive unattended-upgrades
systemctl enable --now unattended-upgrades

echo ""
echo "[✓] Server hardened successfully (KEY-ONLY SSH ENABLED)"
echo ""
