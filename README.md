# bps-setup

Provisioning scripts for the **bpsd9** Rails app on AWS EC2 (Ubuntu LTS).
Run on a clean Ubuntu instance to bake an AMI that can serve any environment
(staging / production) once Capistrano deploys the app.

## What it installs

- Build deps + `nala`
- `julian` user (admin, NOPASSWD sudo, locked password) — the app uid:
  Capistrano deploys as julian, Passenger runs as julian, and the sidekiq
  unit is pinned to `julian:webapp`
- `deploy` user (locked password) — legacy, retained but no longer the
  Capistrano target; it stays in `webapp` so nothing that predates the
  switch breaks
- Hardened sshd: pubkey only, no PAM/password auth, no root login
- Tailscale, logged in to the BPS tailnet, for SSH and Capistrano. It runs
  with `--accept-dns=false`, so the instance keeps the VPC resolver that RDS
  and `internal.bpsd9.org` need
- Redis (sidekiq backend)
- nginx + Phusion Passenger from the official Phusion apt repo
- System rbenv at `/opt/rbenv` (group-writable via `staff`) with Ruby
  4.0.10 (global)
- Node.js 26 + Yarn (via corepack)
- Templated `sidekiq@.service` systemd unit
- GitHub CLI, an ed25519 SSH key for `julian`, and `julian`'s personal
  bash environment from [`bash-env/`](bash-env/)
- `jaws` symlink (`/usr/local/bin/jaws`) from the private
  `jfiander/bpsd9-ssh` repo
- A 2 GB `/swapfile` (swappiness 10), as a memory cushion rather than
  working memory. It's set up before the Ruby compiles, so a build on a
  small instance can't run out of memory first

The script is idempotent — re-run it after pulling updates.

## Run it

There's no public SSH into the VPC, and no jump host. Reach a fresh
instance through `bp`, over the BPS tailnet, using its private IP and the
key you launched it with. The `bpsd9-web` security group accepts SSH from
anywhere in the VPC:

```sh
ssh -J bp ubuntu@<private IP>
```

If no instance in the VPC is on the tailnet, add a temporary SSH rule for
your own address to the new instance's security group instead, and remove
it once setup has logged the instance in to Tailscale.

On the fresh instance, logged in as the default `ubuntu` user:

```sh
sudo apt-get update
sudo apt-get install -y git
git clone https://github.com/jfiander/bps-setup.git ~/bps-setup
sudo bash ~/bps-setup/install.sh
```

The script is interactive at three points:

1. **Paste an additional public key for julian (optional).** Right after
   the user is created, the script seeds
   `/home/julian/.ssh/authorized_keys` from
   `/home/ubuntu/.ssh/authorized_keys` (so the key you launched the
   instance with works for julian immediately) and prompts for an extra
   key. Blank line to accept just the seeded keys.
2. **GitHub login for julian.** The script runs `gh auth login --web` as
   `julian` so it can register the freshly-generated SSH key on GitHub.
   Follow the on-screen one-time code prompt. If you skip, the script
   falls back to printing the public key and pausing while you add it
   manually at <https://github.com/settings/ssh/new>.
3. **Tailscale login.** The script asks for the instance's name on the
   tailnet (such as `bps-production`), then `tailscale up` prints a URL to
   open while signed in to the BPS tailnet. Leave the name blank to skip,
   as when baking an AMI.

## After it finishes

1. Open a second SSH session as `julian` to verify pubkey + sudo work
   **before logging out of `ubuntu`**.
2. In the Tailscale admin console, disable key expiry for the new node.
3. Bake the AMI.
4. Launch a new instance, run `cap <stage> deploy` from your workstation.
5. After the first deploy populates `/var/www/bpsd9/current`, enable the
   sidekiq unit per stage:
   ```sh
   sudo systemctl enable --now sidekiq@production
   ```

## Baking an AMI

The first run of `install.sh` produces a working instance, but if you've
been debugging on it (deploys, gh logins, log accumulation) you'll want
to strip environment-specific state before snapshotting so the AMI is
reusable. Run, logged in as julian:

```sh
sudo bash ~/bps-setup/scripts/prepare-for-ami.sh
```

It stops sidekiq, wipes `/var/www/bpsd9/{releases,current,repo,shared}`,
clears shell histories + caches, resets cloud-init state, removes SSH
host keys + machine-id (regenerated on first boot of derived instances),
truncates logs, removes the temporary `ubuntu` user, and logs out of
Tailscale, deleting the node's identity. That last step ends your session
if you're connected over Tailscale. After it
finishes, stop the instance and run `aws ec2 create-image` (i.e.
`jaws ami staging` from your laptop, which has the `bps` AWS profile).

## Re-running a single step

Each numbered step lives in its own file under [`steps/`](steps/). Pass
a step number or a name substring to run just that one:

```sh
sudo bash install.sh 13          # only step 13 (julian's GitHub setup)
sudo bash install.sh nginx       # only the nginx step
```

Useful when you want to retry a step in isolation after fixing config
without re-walking the earlier steps.

## Layout

| Path | Purpose |
| --- | --- |
| [`install.sh`](install.sh) | Coordinator — sources lib + steps with status banner |
| [`lib/common.sh`](lib/common.sh) | Shared constants, helpers, `pkg_install`, `step_*` |
| [`steps/`](steps/) | One file per numbered step; each is sourced by the coordinator |
| [`scripts/prepare-for-ami.sh`](scripts/prepare-for-ami.sh) | Pre-bake cleanup; run once before snapshotting |
| [`scripts/upload_log_file.sh`](scripts/upload_log_file.sh) | Uploads rotated production logs to S3; step 14 installs it for logrotate |
| [`nginx/bpsd9.conf`](nginx/bpsd9.conf) | nginx + Passenger site config (port 80; ALB terminates TLS) |
| [`sidekiq@.service`](sidekiq@.service) | Templated systemd unit; instance name is the Rails env |
| [`bash-env/`](bash-env/) | Files copied into `/home/julian/` (dotfiles supported) |

## Notes

- The script does not delete the default `ubuntu` user; remove it manually
  once you've confirmed `julian` works.
- `install.sh` truncates `/var/log/*.log` at the end so the baked AMI is
  small. Comment that line out if running on a long-lived host.
- Anything in [`bash-env/`](bash-env/) is `cp -a`'d on top of `julian`'s
  home each run, so manual edits to those files on the server get
  clobbered on re-run.
