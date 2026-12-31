{
  description = "Test hosts combining nixos-base (nspawn/native-linux/wsl platforms) + home-manager-base, for development/verification in the Muse VM";

  inputs = {
    nixos-base.url = "path:/home/hatch/workspace/dev/nixos-base";
    home-manager-base.url = "path:/home/hatch/workspace/dev/home-manager-base";
    # Follow the bases' own inputs where possible to avoid duplicate nixpkgs.
    nixpkgs.follows = "nixos-base/nixpkgs";
  };

  outputs =
    {
      self,
      nixpkgs,
      nixos-base,
      home-manager-base,
      ...
    }:
    let
      system = "x86_64-linux";
      # nix-lib lib (lib.my.*) as wired in the bases' own tests.
      lib = nixos-base.inputs.nix-lib.lib.${system};

      # mkTestHost: same module set for every platform combination;
      # only the system platform, the matching home platform, the
      # hostname and optional extra modules differ.
      mkTestHost =
        {
          platform,
          homePlatform,
          hostName,
          extraModules ? [ ],
        }:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = {
            lib = builtins.removeAttrs lib [ "system" ];
            inherit (nixos-base) inputs;
          };
          modules = [
            nixos-base.nixosModules.${system}.mySystemModules
            nixos-base.nixosModules.${system}.mySystemPlatform.${platform}
            # nixosModules.<system>.nixpkgs is { overlays = [...]; }, so wrap it.
            { nixpkgs = home-manager-base.nixosModules.${system}.nixpkgs; }
            {
              my.system.core.mutableSystem = true;
              users.allowNoPasswordLogin = nixpkgs.lib.mkForce true;
              networking.hostName = nixpkgs.lib.mkForce hostName;

              users.users.mx = {
                isNormalUser = true;
                extraGroups = [ "wheel" ];
              };

              home-manager = {
                useGlobalPkgs = true;
                useUserPackages = true;
                backupFileExtension = "hm-backup";
                users.mx = {
                  imports = [
                    home-manager-base.nixosModules.${system}.myHomeModules
                    home-manager-base.nixosModules.${system}.myHomePlatform.${homePlatform}
                  ];
                  # modules/editor fetches vim plugins with
                  # builtins.fetchGit (libgit2), which cannot traverse
                  # this VM's authenticated egress proxy. Disabling
                  # neovim keeps the rest of the module set evaluable.
                  programs.neovim.enable = nixpkgs.lib.mkForce false;
                  home.packages = nixpkgs.lib.mkForce [ ];
                  home = {
                    username = "mx";
                    homeDirectory = "/home/mx";
                    stateVersion = "25.05";
                  };
                  my.home = {
                    networks.hostname = hostName;
                    languages.shell.enable = true;
                  };
                };
              };
            }
          ]
          ++ extraModules;
        };
    in
    {
      nixosConfigurations = {
        testhost = mkTestHost {
          platform = "nspawn";
          homePlatform = "native-linux";
          hostName = "testhost";
        };

        testhost-native-linux = mkTestHost {
          platform = "native-linux";
          homePlatform = "native-linux";
          hostName = "testhost-native-linux";
          extraModules = [
            {
              # Dummy root filesystem / bootloader: this host is only
              # evaluated and built, never installed or booted.
              fileSystems."/" = {
                device = "/dev/disk/by-label/nixos";
                fsType = "ext4";
              };
              boot.loader.grub = {
                enable = true;
                device = "/dev/sda";
              };
            }
          ];
        };

        testhost-wsl = mkTestHost {
          platform = "wsl";
          homePlatform = "wsl";
          hostName = "testhost-wsl";
          extraModules = [
            {
              # WSL default user must be an existing normal user.
              my.system.platform.settings.wsl.defaultUser = "mx";
              # home-manager-base wsl platform requires a Windows user
              # name (no default); dummy value for build testing.
              home-manager.users.mx.my.home.platform.settings.windows.user.name = "mx";
            }
          ];
        };
      };

      # Standalone home-manager activationPackage (no NixOS needed).
      homeConfigurations.mx =
        let
          hm = home-manager-base.inputs.home-manager;
          pkgs = import nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };
        in
        hm.lib.homeManagerConfiguration {
          inherit pkgs;
          lib = lib;
          modules = [
            home-manager-base.homeManagerModules.${system}.myHomeModules
            home-manager-base.homeManagerModules.${system}.myHomePlatform.native-linux
            { programs.neovim.enable = nixpkgs.lib.mkForce false;
                home.packages = nixpkgs.lib.mkForce [ ]; }
            {
              home = {
                username = "mx";
                homeDirectory = "/home/mx";
                stateVersion = "25.05";
              };
              my.home = {
                networks.hostname = "testhost";
                languages.shell.enable = true;
              };
            }
          ];
        };
    };
}
