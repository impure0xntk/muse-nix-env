#!/usr/bin/env bash
# Enter the built NixOS testhost userland via bubblewrap.
#
# systemd-nspawn cannot mount sysfs in this VM (EPERM), and systemd as
# PID 1 dies early (RLIMIT_CORE / cgroup restrictions), so a full
# container boot is not possible here. What does work: bwrap with a
# PID/UTS namespace running the NixOS userland directly, after the
# activation script has populated /etc in the rootfs.
#
# Usage:
#   ./run-rootfs.sh              # interactive bash in the rootfs
#   ./run-rootfs.sh systemctl --version
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/env.sh"
ROOT="$SCRIPT_DIR/rootfs"
TOP="$(cat "$SCRIPT_DIR/toplevel.path")"

mkdir -p "$ROOT"/{etc,var,home,root,tmp,sbin,proc,sys,dev,run}
ln -sfn "$TOP/init" "$ROOT/sbin/init"

if [ $# -eq 0 ]; then
  set -- "$TOP/sw/bin/bash" -l
fi

exec env -u LD_PRELOAD bwrap \
  --bind "$ROOT" / \
  --bind "$(dirname "$SCRIPT_DIR")/nix-root" /nix \
  --proc /proc --dev /dev --tmpfs /run \
  --unshare-pid --unshare-uts --hostname testhost \
  --setenv PATH "$TOP/sw/bin:/run/current-system/sw/bin" \
  --setenv HOME /root \
  "$@"
