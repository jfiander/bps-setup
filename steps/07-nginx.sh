# nginx + Phusion Passenger from the official Phusion apt repo.
install -d -m 0755 /etc/apt/keyrings

# Don't hardcode signing-key IDs: Phusion rotates them and publishes each new key as a new file. The
# original auto-bundle still holds only the 2013 key, while the repos have signed with the key in the
# -2025 file since January 2026. A keyserver fetch by ID once failed without stopping the build, and
# `bp` silently stopped seeing Passenger updates. So seed both published files, find whichever key(s)
# actually sign this codename's Release, fetch any still missing from a keyserver, and verify against
# the real Release signature (exactly what apt checks). Fail rather than write a repo apt can't verify.
# Same approach as the USPS setup tree.
: >"${PHUSION_KEYRING}"
for key_file in auto-software-signing-gpg-key.txt auto-software-signing-gpg-key-2025.txt; do
  curl -fsSL "https://oss-binaries.phusionpassenger.com/${key_file}" | gpg --dearmor >>"${PHUSION_KEYRING}"
done

# Throwaway GNUPGHOME so we don't depend on /root/.gnupg existing and don't leave dirmngr state behind.
GPG_TMP=$(mktemp -d)
chmod 700 "${GPG_TMP}"
REL="https://oss-binaries.phusionpassenger.com/apt/passenger/dists/${UBUNTU_CODENAME}"
curl -fsSL "${REL}/Release"     -o "${GPG_TMP}/Release"
curl -fsSL "${REL}/Release.gpg" -o "${GPG_TMP}/Release.gpg"
VERIFY=(gpg --homedir "${GPG_TMP}" --no-default-keyring --keyring "${PHUSION_KEYRING}"
        --status-fd 1 --verify "${GPG_TMP}/Release.gpg" "${GPG_TMP}/Release")
# grep reads all of gpg's status output (no -q), so an early exit can't SIGPIPE gpg under pipefail.
release_verifies() { "${VERIFY[@]}" 2>/dev/null | grep '^\[GNUPG:\] VALIDSIG' >/dev/null; }
# Key id(s) named by the signature, whether or not we already hold them.
mapfile -t SIG_IDS < <("${VERIFY[@]}" 2>/dev/null \
  | awk '/^\[GNUPG:\] (NO_PUBKEY|ERRSIG|GOODSIG|VALIDSIG)/ {print $3}' | sort -u)
for ks in hkp://keyserver.ubuntu.com:80 hkps://keys.openpgp.org; do
  release_verifies && break
  [ "${#SIG_IDS[@]}" -gt 0 ] && gpg --homedir "${GPG_TMP}" --no-default-keyring \
    --keyring "${PHUSION_KEYRING}" --keyserver "${ks}" --recv-keys "${SIG_IDS[@]}" >/dev/null 2>&1 || true
done
if ! release_verifies; then
  gpgconf --homedir "${GPG_TMP}" --kill all 2>/dev/null || true
  rm -rf "${GPG_TMP}"
  echo "ERROR: Passenger ${UBUNTU_CODENAME} Release signature won't verify (signed by: ${SIG_IDS[*]:-unknown})" >&2
  exit 1
fi
gpgconf --homedir "${GPG_TMP}" --kill all 2>/dev/null || true
rm -rf "${GPG_TMP}"
chmod 0644 "${PHUSION_KEYRING}"

cat >/etc/apt/sources.list.d/passenger.list <<EOF
deb [signed-by=${PHUSION_KEYRING}] https://oss-binaries.phusionpassenger.com/apt/passenger ${UBUNTU_CODENAME} main
EOF
apt-get update -y
pkg_install nginx libnginx-mod-http-passenger

install -m 0644 "${OPS_DIR}/nginx/bpsd9.conf" /etc/nginx/sites-available/bpsd9.conf
ln -sf /etc/nginx/sites-available/bpsd9.conf /etc/nginx/sites-enabled/bpsd9.conf
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl enable --now nginx
systemctl reload nginx
