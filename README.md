# NixOS / home-manager development and verification environment (inside the Muse VM)

Verified: 2026-12-31. Targets: impure0xntk/nixos-base (7b21dd2),
home-manager-base (2452149). Both repositories are module libraries and
define no real hosts (no nixosConfigurations / homeConfigurations).
Verification uses their checks plus the test-host flake in this
directory (`host/`).

## Layout

```
~/workspace/dev/
  nix-root/           Nix store contents (bind-mounted on /nix; persists with home)
  nixos-base/         clone
  home-manager-base/  clone
  muse-nix-env/
    setup.sh          idempotent setup (also restores after a VM replacement)
    env.sh            source in each shell (mount + PATH + shim)
    nixbuild.sh       nix build wrapper (retries around /homeless-shelter)
    run-rootfs.sh     enter the NixOS userland via bwrap
    no-xattr-remove.c source of the LD_PRELOAD shim
    host/flake.nix    three test hosts (nspawn / native-linux / wsl + HM)
    rootfs/           activated rootfs
    toplevel.path     store path of the built toplevel
```

## Usage

```bash
~/workspace/dev/muse-nix-env/setup.sh          # first run / after VM replacement (idempotent)
source ~/workspace/dev/muse-nix-env/env.sh     # required in each shell

cd ~/workspace/dev/nixos-base
../muse-nix-env/nixbuild.sh .#checks.x86_64-linux.platform-nspawn --no-link

cd ~/workspace/dev/muse-nix-env/host
../nixbuild.sh .#nixosConfigurations.testhost.config.system.build.toplevel --no-link --print-out-paths
../nixbuild.sh .#nixosConfigurations.testhost-native-linux.config.system.build.toplevel --no-link --print-out-paths
../nixbuild.sh .#nixosConfigurations.testhost-wsl.config.system.build.toplevel --no-link --print-out-paths
../nixbuild.sh .#homeConfigurations.mx.activationPackage --no-link --print-out-paths

~/workspace/dev/muse-nix-env/run-rootfs.sh     # enter the NixOS userland
```

## Verification results (2026-12-31)

What worked:

- Nix 2.36.1 single-user install (flakes enabled, sandbox=false)
- Cloning both repositories (public, no authentication needed)
- `checks.x86_64-linux.platform-nspawn` builds (including toplevel, ~4m49s)
- Test-host toplevel builds
  (`/nix/store/kl67878b38lrggb49dah8s68x0g4mzyb-nixos-system-testhost-26.11.20261201.6e56c29`):
  nixos-base mySystemModules + platform.nspawn + home-manager-base
  myHomeModules (neovim disabled, see constraints below) + user mx
- Standalone home-manager activationPackage builds (~24s)
- NixOS userland runs under chroot / bwrap: activation script executes,
  /etc is generated, home directories for users mx/nixos are created

What did not work:

- **systemd-nspawn boot**: mounting sysfs fails with EPERM
  (`Failed to mount sysfs ... Operation not permitted`).
  --bind-ro=/sys does not help (nspawn mounts it itself).
- **systemd as PID 1** (bwrap --as-pid-1): reaches Stage 2 and
  activation, then exits after
  `Failed to set RLIMIT_CORE: Operation not permitted`.
  Same with --cap-add ALL. Likely cgroup/permission constraints.
- **QEMU VM test** (`checks.core-minimal2`): no /dev/kvm (TCG would be
  needed), but the linux-modules build fails before that with
  `cp: ... modules.cer ... are the same file`, so it is never reached.
- **home-manager-base checks.homeManagerModules evaluation**:
  git fetches inside builders fail SSL verification against the proxy's
  MITM certificate (`self-signed certificate in certificate chain`).
  Also, modules/editor uses builtins.fetchGit (libgit2), which cannot
  traverse the authenticated egress proxy and fails with
  `Failed to fetch git repository`. The test hosts therefore disable
  programs.neovim.

### Additional test-host combinations (2026-12-31)

`host/flake.nix` was refactored around `mkTestHost`, adding
`testhost-native-linux` and `testhost-wsl` next to the existing
`testhost` (nspawn). The module set is shared (mySystemModules +
myHomeModules + user mx, neovim disabled); only the system platform,
the matching home platform, and the hostname differ.
Dummy settings that turned out to be required:

- native-linux: `fileSystems."/"` (by-label/nixos, ext4) and
  `boot.loader.grub` (/dev/sda). For evaluation/build only; nothing
  is installed.
- wsl: `my.system.platform.settings.wsl.defaultUser = "mx"` and
  `my.home.platform.settings.windows.user.name = "mx"`, which the
  home-manager-base wsl platform requires (no default).

Results:

| Target | Evaluation (drvPath) | toplevel build |
| --- | --- | --- |
| testhost (nspawn) | OK (23s) | previously OK (above) |
| testhost-native-linux | OK (17s) | **fails** (below) |
| testhost-wsl | OK (9s) | OK (227s) |
| checks.platform-native-linux | OK | **fails** (below, confirmed in 38s) |
| checks.platform-wsl | OK | **fails** (below) |

- testhost-wsl toplevel:
  `/nix/store/y7n670qjydmqk0nvy86dfyvz5gadfa3n-nixos-system-testhost-wsl-26.11.20261201.6e56c29`
- Both native-linux failures are in the `linux-zen-7.3.6-modules`
  build: `cp: .../modules.cer and 'modules.cer' are the same file`.
  This is the same failure already seen with core-minimal2 and is
  specific to this VM (no sandbox), not a configuration problem.
  It reproduces with the single derivation alone (26s).
  Note that nixbuild.sh retrying 30 times took 532s; retries are
  wasted on deterministic failures.
- checks.platform-wsl fails while building `vim-full-9.2.1252` from
  source: `chmod: ... Operation not permitted` (chmod EPERM on the
  store, same family as constraint 4). Evaluation and assertions pass;
  the build of the toplevel string reference is what fails.
  testhost-wsl completed using only cached packages.

## VM-specific constraints and workarounds

1. **The mount namespace is separate per exec.** The /nix bind mount
   must be redone in each shell → source env.sh. /nix cannot be a
   symlink (Nix refuses), so a bind mount is required.
2. **Files fetched over the network carry non-removable xattrs**
   (`user.hatch_tainted*`), and Nix store normalization dies with
   EPERM. → LD_PRELOAD no-xattr-remove.so (set up by env.sh).
   listxattr also returns ERANGE, so the shim hides them wholesale.
3. **No build sandbox** (namespace constraints) → sandbox=false,
   build-users-group= (no nixbld group).
4. **chmod by builders gets EPERM** (on the tainted home filesystem)
   → build-dir on tmpfs (/tmp/nix-builds, 4G), set by env.sh.
5. **The /homeless-shelter problem**: without a sandbox, Go and
   similar builders create $HOME=/homeless-shelter, and Nix then
   refuses the next derivation in the same invocation.
   → nixbuild.sh removes it and retries (--max-jobs 1).
6. **fetchGit and in-builder network fetches cannot traverse the
   proxy** (libgit2 cannot use the authenticated proxy; builders have
   no CA/proxy environment). Flake input fetching and substitution
   from cache.nixos.org do work.
7. Home persists, but right after a VM replacement recent writes can
   roll back (the VM actually switched mid-work and /nix was lost).
   The store lives under home so it usually survives, but that is not
   guaranteed. If it is gone, re-run setup.sh and rebuild
   (re-fetched from cache).

The inputs in `host/flake.nix` are intentionally absolute paths
(`path:/home/hatch/workspace/dev/...`). Relative paths
(`path:../../nixos-base`) point outside the store copy of the git
flake and fail pure evaluation, as confirmed on 2026-12-31.
If you clone elsewhere, rewrite those two lines.

## Disk and time estimates

- nix-root: ~8.1GB (after building toplevel + HM + the check set)
- First flake input fetch: a few minutes (slow through the proxy).
  Cached afterwards.
- First toplevel build: ~20 minutes total (including retries,
  dominated by downloads)

## Recovery after a VM replacement

1. Run `~/workspace/dev/muse-nix-env/setup.sh` (idempotent: recreates
   nix.conf, bind-mounts /nix, reinstalls Nix, checks clones,
   rebuilds the shim).
2. `source ~/workspace/dev/muse-nix-env/env.sh`
3. Rebuild the targets you need with nixbuild.sh. Seconds if the
   store survived, re-fetched from cache if not.
