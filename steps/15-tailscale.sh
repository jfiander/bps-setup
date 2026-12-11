# Tailscale, so SSH and Capistrano reach this instance over the BPS tailnet. There's no jump host.
#
# The login is interactive: `tailscale up` prints a URL to open while signed in to the BPS tailnet.
# Leave the name blank to skip it, as when baking an AMI, since a logged-in node's identity would be
# cloned with the image. scripts/prepare-for-ami.sh logs out and drops it.
#
# --accept-dns=false keeps the VPC resolver, which RDS and internal.bpsd9.org need. The tailnet's DNS
# settings could otherwise take it over. No --ssh: sshd and its keys stay in charge of logins.
install -d -m 0755 /etc/apt/keyrings
curl -fsSL "https://pkgs.tailscale.com/stable/ubuntu/${UBUNTU_CODENAME}.noarmor.gpg" -o "${TAILSCALE_KEYRING}"
chmod 0644 "${TAILSCALE_KEYRING}"
cat >/etc/apt/sources.list.d/tailscale.list <<EOF
deb [signed-by=${TAILSCALE_KEYRING}] https://pkgs.tailscale.com/stable/ubuntu ${UBUNTU_CODENAME} main
EOF
# A plain `apt-get update` only warns when a Release won't verify, and keeps the previous index (how
# `bp` silently stopped seeing Passenger updates). So update this source alone, with warnings as errors.
apt-get update -y --error-on=any \
  -o Dir::Etc::SourceList=/etc/apt/sources.list.d/tailscale.list \
  -o Dir::Etc::SourceParts=- -o APT::Get::List-Cleanup=0
pkg_install tailscale
systemctl enable --now tailscaled

if tailscale status >/dev/null 2>&1; then
  echo "Tailscale is already logged in; keeping its name."
  tailscale set --accept-dns=false
else
  echo
  echo "==> Log this instance in to the BPS tailnet (interactive)."
  echo "    tailscale up prints a URL: open it while signed in to the BPS tailnet."
  echo "    Leave the name blank to skip, as when baking an AMI."
  read -r -p "Tailscale name (e.g. bps-production): " TAILSCALE_NAME
  if [[ -n ${TAILSCALE_NAME} ]]; then
    tailscale up --hostname="${TAILSCALE_NAME}" --accept-dns=false
    echo "Now disable key expiry for ${TAILSCALE_NAME} in the Tailscale admin console."
  else
    echo "Skipped. To log in later: sudo tailscale up --hostname=<name> --accept-dns=false"
  fi
fi
