# NixOS / home-manager 開発・動作確認環境（Muse VM内）

検証日: 2026-12-31。対象: impure0xntk/nixos-base (7b21dd2), home-manager-base (2452149)。
両リポジトリともモジュールライブラリで、実ホスト定義（nixosConfigurations /
homeConfigurations）は持たない。動作確認は checks と、このディレクトリの
テストホスト flake (`host/`) で行う。

## 構成

```
~/workspace/dev/
  nix-root/           Nixストア実体（/nixへbind mount。ホーム永続なので残る）
  nixos-base/         clone
  home-manager-base/  clone
  muse-nix-env/
    setup.sh          冪等セットアップ（VM置換後の復旧もこれ）
    env.sh            各シェルでsourceする（mount + PATH + shim）
    nixbuild.sh       nix buildラッパ（/homeless-shelter回避リトライ）
    run-rootfs.sh     bwrapでNixOSユーザーランドに入る
    no-xattr-remove.c LD_PRELOADシムのソース
    host/flake.nix    テストホスト3種（nspawn / native-linux / wsl + HM）
    rootfs/           activation済みrootfs
    toplevel.path     ビルド済みtoplevelのストアパス
```

## 使い方

```bash
~/workspace/dev/muse-nix-env/setup.sh          # 初回・VM置換後（冪等）
source ~/workspace/dev/muse-nix-env/env.sh     # シェルごとに必須

cd ~/workspace/dev/nixos-base
../muse-nix-env/nixbuild.sh .#checks.x86_64-linux.platform-nspawn --no-link

cd ~/workspace/dev/muse-nix-env/host
../nixbuild.sh .#nixosConfigurations.testhost.config.system.build.toplevel --no-link --print-out-paths
../nixbuild.sh .#nixosConfigurations.testhost-native-linux.config.system.build.toplevel --no-link --print-out-paths
../nixbuild.sh .#nixosConfigurations.testhost-wsl.config.system.build.toplevel --no-link --print-out-paths
../nixbuild.sh .#homeConfigurations.mx.activationPackage --no-link --print-out-paths

~/workspace/dev/muse-nix-env/run-rootfs.sh     # NixOSユーザーランドに入る
```

## 検証結果（2026-12-31）

できたこと:

- Nix 2.36.1 single-userインストール（flakes有効、sandbox=false）
- 両リポジトリのclone（公開リポジトリ、認証不要）
- `checks.x86_64-linux.platform-nspawn` ビルド成功（toplevel含む、約4分49秒）
- テストホスト toplevel ビルド成功
  (`/nix/store/kl67878b38lrggb49dah8s68x0g4mzyb-nixos-system-testhost-26.11.20261201.6e56c29`)
  nixos-base mySystemModules + platform.nspawn + home-manager-base
  myHomeModules（neovim無効化、下記制約）+ ユーザーmx
- standalone home-manager activationPackage ビルド成功（約24秒）
- chroot / bwrap でNixOSユーザーランド実行、activation script実行、
  /etc生成、ユーザーmx/nixosのホーム作成まで確認

できなかったこと:

- **systemd-nspawn起動**: sysfsマウントがEPERMで失敗
  (`Failed to mount sysfs ... Operation not permitted`)。
  --bind-ro=/sys でも回避不可（nspawnが自前でmountする）。
- **systemd PID 1起動**（bwrap --as-pid-1）: Stage 2とactivationまでは
  進むが `Failed to set RLIMIT_CORE: Operation not permitted` の後に終了。
  --cap-add ALLでも同じ。cgroup/権限制約が原因とみられる。
- **QEMU VMテスト** (`checks.core-minimal2`): /dev/kvmなし（TCG前提）だが、
  その手前で linux-modules ビルドが
  `cp: ... modules.cer ... are the same file` で失敗し未到達。
- **home-manager-base の checks.homeManagerModules 評価**:
  ビルダー内git取得がproxyのMITM証明書でSSL検証失敗
  (`self-signed certificate in certificate chain`)。
  また modules/editor の builtins.fetchGit（libgit2）は認証付き
  egress proxyを通れず `Failed to fetch git repository` になる。
  そのためテストホストでは programs.neovim を無効化している。

### テストホスト組み合わせ追加（2026-12-31）

`host/flake.nix` を `mkTestHost` に共通化し、既存 `testhost`（nspawn）に加えて
`testhost-native-linux` と `testhost-wsl` を追加した。モジュール構成は共通
（mySystemModules + myHomeModules + ユーザーmx、neovim無効化）で、
system platform と対応する home platform、ホスト名だけが異なる。
追加で必要だったダミー設定:

- native-linux: `fileSystems."/"`（by-label/nixos, ext4）と
  `boot.loader.grub`（/dev/sda）。評価・ビルド専用でインストールはしない。
- wsl: `my.system.platform.settings.wsl.defaultUser = "mx"` と、
  home-manager-base wsl platform が必須とする
  `my.home.platform.settings.windows.user.name = "mx"`（デフォルトなし）。

結果:

| 対象 | 評価 (drvPath) | toplevelビルド |
| --- | --- | --- |
| testhost (nspawn) | 成功（23秒） | 既存成功（上記） |
| testhost-native-linux | 成功（17秒） | **失敗**（下記） |
| testhost-wsl | 成功（9秒） | 成功（227秒） |
| checks.platform-native-linux | 成功 | **失敗**（下記、38秒で失敗確定） |
| checks.platform-wsl | 成功 | **失敗**（下記） |

- testhost-wsl toplevel:
  `/nix/store/y7n670qjydmqk0nvy86dfyvz5gadfa3n-nixos-system-testhost-wsl-26.11.20261201.6e56c29`
- native-linux系の失敗はどちらも `linux-zen-7.3.6-modules` のビルドで
  `cp: .../modules.cer and 'modules.cer' are the same file`。
  既存の core-minimal2 で確認済みの失敗と同一で、構成の問題ではなく
  このVM（sandboxなし）固有とみられる。単体derivationでも再現（26秒）。
  なお nixbuild.sh のリトライ30回で532秒かかった。決定的な失敗では
  リトライが無駄になる点に注意。
- checks.platform-wsl の失敗は `vim-full-9.2.1252` のソースビルド中の
  `chmod: ... Operation not permitted`（ストア上のchmod EPERM、制約4と同系）。
  評価とアサーション自体は通っており、toplevel文字列参照のビルドで落ちる。
  testhost-wsl 側はキャッシュ済みパッケージのみで完走した。

## このVM固有の制約と回避策

1. **mount namespaceがexecごとに分離**される。/nix のbind mountは
   シェルごとにやり直しが必要 → env.shをsourceする。
   /nix をsymlinkにするとNixが拒否するのでbind mount必須。
2. **ネットワーク取得ファイルに除去不可のxattr**
   (`user.hatch_tainted*`) が付き、Nixのストア正規化がEPERMで落ちる。
   → no-xattr-remove.so をLD_PRELOAD（env.shが設定）。
   listxattrもERANGEになるため一括で隠蔽している。
3. **ビルドサンドボックス不可**（namespace制約）→ sandbox=false、
   build-users-group=（nixbldグループなし）。
4. **ビルダーのchmodがEPERM**（taintされたホームFS上）→
   build-dirをtmpfs (/tmp/nix-builds, 4G) にする（env.shが設定）。
5. **/homeless-shelter問題**: sandboxなしではGo等のビルダーが
   $HOME=/homeless-shelter を作り、同一invocation内の次のderivationが
   拒否される。→ nixbuild.sh が削除＋リトライ（--max-jobs 1）。
6. **fetchGit / ビルダー内ネットワーク取得はproxyを通れない**
   （libgit2は認証付きproxy不可、ビルダーはCA/プロキシ環境なし）。
   flake input取得とcache.nixos.orgからのsubstitutionは可能。
7. ホームは永続だが、VM置換直後は直近の書き込みが巻き戻ることがある
   （実際に作業中にVMが切り替わり、/nixの中身が消えた）。
   ストアはホーム配下にあるので通常は残るが、保証はない。
   消えたら setup.sh 再実行＋再ビルド（cacheから再取得）。

なお `host/flake.nix` の input は絶対パス
(`path:/home/hatch/workspace/dev/...`) のままにしてある。相対パス
(`path:../../nixos-base`) は git flake がストアへコピーされた時点で
外を指し、pure evaluation で失敗することを確認済み（2026-12-31）。
clone先を変える場合はこの2行を書き換える。

## ディスク・時間の目安

- nix-root: 約8.1GB（toplevel + HM + check一式ビルド後）
- 初回flake input取得: 数分（proxy経由で遅い）。2回目以降はキャッシュ。
- toplevel初回ビルド: 合計20分程度（リトライ込み、ダウンロード支配）

## VM置換後の復旧手順

1. `~/workspace/dev/muse-nix-env/setup.sh` を実行（冪等。nix.conf再作成、
   /nix bind mount、Nix再インストール、clone確認、shim再ビルド）。
2. `source ~/workspace/dev/muse-nix-env/env.sh`
3. 必要なターゲットを nixbuild.sh で再ビルド。
   ストアが残っていれば数秒、消えていればcacheから再取得。
