# Shared environment for install.sh and individual step scripts.
#
# Sourced by ../install.sh and (optionally) by ../steps/*.sh when
# running a single step manually:
#
#   sudo bash -c '. lib/common.sh && . steps/13-julian-github.sh'

set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

if [[ $EUID -ne 0 ]]; then
  echo "must be run as root (sudo)" >&2
  exit 1
fi

if ! grep -qi ubuntu /etc/os-release; then
  echo "targets Ubuntu only" >&2
  exit 1
fi

UBUNTU_CODENAME="$(. /etc/os-release && echo "${VERSION_CODENAME}")"

# Path / version constants. Keep this list in sync with the rest of the
# tree; step files only consume these, never redefine them.
RBENV_ROOT=/opt/rbenv
RUBY_VERSIONS=(4.0.10)
RUBY_GLOBAL=4.0.10
SWAP_SIZE=2G
NODE_MAJOR=26
APP_NAME=bpsd9
APP_ROOT=/var/www/${APP_NAME}
JULIAN_HOME=/home/julian
JULIAN_SSH_KEY="${JULIAN_HOME}/.ssh/github"
# GitHub account that owns the private repos this AMI clones (bpsd9-ssh,
# etc.). Used by step 13 to verify gh is logged in as the right user.
EXPECTED_GH_USER=jfiander
PHUSION_KEYRING=/etc/apt/keyrings/phusion.gpg
TAILSCALE_KEYRING=/etc/apt/keyrings/tailscale.gpg

# Resolve the setup-repo root (parent of lib/) regardless of how the
# caller invoked us.
OPS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Ubuntu 26.04's uutils `install` fails `install ... /dev/stdin <dest>` when <dest> already exists,
# so every re-run broke. Buffer stdin to a temp file first. Same as the USPS setup tree.
install_stdin() {
  local dest=${*: -1} tmp
  tmp=$(mktemp)
  cat >"${tmp}"
  install "${@:1:$#-1}" "${tmp}" "${dest}" || { rm -f "${tmp}"; return 1; }
  rm -f "${tmp}"
}

# Group-writable rbenv tree, so staff members (julian, deploy) can install gems and Rubies. Setgid on
# DIRECTORIES ONLY, so new files inherit the staff group. A recursive setgid (g+s) would also flag
# regular files: a setgid `ruby` binary runs with egid != gid, and Ruby then refuses `-r` ("no -r allowed
# while running setgid") and ignores RUBYOPT, which breaks `bundle exec`. So: rwX for perms, setgid only
# on dirs, and strip any stray setgid an earlier `chmod -R g+s` left on files. Steps 09 and 10 write
# into the tree as root, whose umask leaves new files group-read-only, so each re-applies this when
# done. Same as the USPS setup tree.
rbenv_group_perms() {
  chgrp -R staff "${RBENV_ROOT}"
  chmod -R g+rwX "${RBENV_ROOT}"
  find "${RBENV_ROOT}" -type d -exec chmod g+s {} +
  find "${RBENV_ROOT}" -type f -perm -2000 -exec chmod g-s {} +
}

pkg_install() { nala install -y --no-install-recommends "$@"; }

# If rbenv has already been installed (by step 9 or a previous run),
# put it on PATH so later steps can call rbenv/gem/bundle directly.
# This is the difference that lets `sudo bash install.sh 10` work in
# isolation: step 9 also does this, but a single-step invocation skips
# step 9 entirely.
if [[ -x ${RBENV_ROOT}/bin/rbenv ]]; then
  export RBENV_ROOT
  export PATH="${RBENV_ROOT}/bin:${RBENV_ROOT}/shims:${PATH}"
  eval "$(rbenv init -)"
fi

ensure_user() {
  local user=$1 sudoer=$2
  if ! id -u "${user}" >/dev/null 2>&1; then
    useradd --create-home --shell /bin/bash "${user}"
  fi
  passwd -l "${user}" >/dev/null
  install -d -m 0700 -o "${user}" -g "${user}" "/home/${user}/.ssh"
  if [[ "${sudoer}" == "sudo" ]]; then
    usermod -aG sudo "${user}"
  fi
}

# --- Status banner -----------------------------------------------------
#
# install.sh seeds SCRIPT_START before sourcing this file; standalone
# step invocations get their own clock.
SCRIPT_START=${SCRIPT_START:-${SECONDS}}
TOTAL_STEPS=${TOTAL_STEPS:-14}
STEP_NUM=${STEP_NUM:-0}

fmt_duration() {
  local s=$1
  printf '%02d:%02d' $((s / 60)) $((s % 60))
}

step_start() {
  local name=$1
  STEP_NUM=$((STEP_NUM + 1))
  STEP_STARTED=${SECONDS}
  printf '\n=== [%d/%d] %s — total %s ===\n' \
    "${STEP_NUM}" "${TOTAL_STEPS}" "${name}" \
    "$(fmt_duration $((SECONDS - SCRIPT_START)))"
}

step_summary() {
  printf '\n=== install.sh complete: %d/%d steps, total %s ===\n' \
    "${STEP_NUM}" "${TOTAL_STEPS}" \
    "$(fmt_duration $((SECONDS - SCRIPT_START)))"
}
