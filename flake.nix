{
  description = "NixOS systems and tools by 66Ton99";

  inputs = {
    # Pin our primary nixpkgs repository. This is the main nixpkgs repository
    # we'll use for our configurations. Be very careful changing this because
    # it'll impact your entire system.
    nixpkgs.url = "github:nixos/nixpkgs/nixos-25.11";

    # Use the current stable NixOS release for the T2 Linux machine.
    nixpkgs-ton-machine.url = "https://releases.nixos.org/nixos/26.11/nixos-26.11.3468.a70507a5bf7d/nixexprs.tar.xz";
    nixos-hardware.url = "path:/mnt/src/nixos-hardware";
    nixos-hardware.inputs.nixpkgs.follows = "nixpkgs-ton-machine";

    # We use the unstable nixpkgs repo for some packages.
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixpkgs-unstable";

    # nixpkgs-unstable moved to 26.11, which no longer supports Intel Macs.
    # Keep x86_64-darwin on the newest supported branch instead.
    nixpkgs-unstable-x86_64-darwin.url = "github:nixos/nixpkgs/nixpkgs-26.05-darwin";

    # My unstable fork for packages I want ahead of the main pin.
    ton-unstable.url = "github:66Ton99/nixpkgs/nixos-unstable";

    # Master nixpkgs is used for really bleeding edge packages. Warning
    # that this is extremely unstable and shouldn't be relied on. Its
    # mostly for testing.
    nixpkgs-master.url = "github:nixos/nixpkgs";
    ton.url = "github:66Ton99/nixpkgs";

    # Build a custom WSL installer
    nixos-wsl.url = "github:nix-community/NixOS-WSL";
    nixos-wsl.inputs.nixpkgs.follows = "nixpkgs";

    # snapd
    nix-snapd.url = "github:nix-community/nix-snapd";
    nix-snapd.inputs.nixpkgs.follows = "nixpkgs";

    # Hugging Face packages
    hf-nix.url = "github:huggingface/hf-nix";
    hf-nix.inputs.nixpkgs.follows = "nixpkgs";

    # Prebuilt OpenClaw CLI published by upstream. Keep this as an input so
    # the source hash lives in flake.lock instead of the package expression.
    openclaw-npm = {
      url = "https://registry.npmjs.org/openclaw/-/openclaw-2026.6.5.tgz";
      flake = false;
    };

    # Keep Codex's standalone zsh integration asset pinned separately; recent
    # releases no longer publish it, while completions come from codexPkg.
    codex-zsh = {
      url = "https://github.com/openai/codex/releases/download/rust-v0.121.0/codex-zsh";
      flake = false;
    };

    home-manager = {
      # Keep Home Manager on the release branch matching nixpkgs. Newer
      # master revisions can depend on nixpkgs library files that are not
      # present in this channel yet.
      url = "github:nix-community/home-manager/release-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # ton-machine uses NixOS 26.11 and needs the matching Home Manager modules.
    home-manager-ton-machine = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs-ton-machine";
    };

    darwin = {
      url = "github:nix-darwin/nix-darwin/nix-darwin-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # I think technically you're not supposed to override the nixpkgs
    # used by neovim but recently I had failures if I didn't pin to my
    # own. We can always try to remove that anytime.
#    neovim-nightly-overlay = {
#      url = "github:nix-community/neovim-nightly-overlay";
#    };

    # Other packages
#    jujutsu.url = "github:martinvonz/jj";
#    zig.url = "github:ton/zig-overlay";

    # Non-flakes
#    theme-bobthefish.url = "github:oh-my-fish/theme-bobthefish/e3b4d4eafc23516e35f162686f08a42edf844e40";
#    theme-bobthefish.flake = false;
#    fish-fzf.url = "github:jethrokuan/fzf/24f4739fc1dffafcc0da3ccfbbd14d9c7d31827a";
#    fish-fzf.flake = false;
#    fish-foreign-env.url = "github:oh-my-fish/plugin-foreign-env/dddd9213272a0ab848d474d0cbde12ad034e65bc";
#    fish-foreign-env.flake = false;
  };

  outputs = { self, nixpkgs, home-manager, darwin, ... }@inputs: let
    # Overlays is the list of overlays we want to apply from flake inputs.
    overlays = [
#      inputs.jujutsu.overlays.default
#      inputs.zig.overlays.default
      (final: prev: let
        hostSystem = prev.stdenv.hostPlatform.system;
        nixpkgsConfig = {
          allowUnfree = true;
        } // prev.lib.optionalAttrs (hostSystem == "x86_64-darwin") {
          allowDeprecatedx86_64Darwin = true;
        };

        tonUnstableBase = import inputs.ton-unstable {
          system = hostSystem;
          config = nixpkgsConfig;
        };
        unstableInput =
          if hostSystem == "x86_64-darwin"
          then inputs.nixpkgs-unstable-x86_64-darwin
          else inputs.nixpkgs-unstable;
        unstableBase = import unstableInput {
          system = hostSystem;
          config = nixpkgsConfig;
        };
        openclaw-bin = unstableBase.callPackage ./pkgs/openclaw-bin.nix {
          openclawSrc = inputs.openclaw-npm;
        };
      in rec {
        # OCI CLI 3.82.0 imports urllib3 from its Object Storage transfer
        # manager but omits it from the package's declared dependencies.
        # Keep it in the CLI's Python environment so service commands load.
        oci-cli = prev.oci-cli.overridePythonAttrs (old: {
          dependencies = (old.dependencies or [ ]) ++ [ prev.python3Packages.urllib3 ];
        });

        # Want the latest version of these
        claude-code = unstableInput.legacyPackages.${hostSystem}.claude-code;
        nushell = unstableInput.legacyPackages.${hostSystem}.nushell;

        unstable = unstableBase // {
          openclaw = openclaw-bin;
        };

        ton = import inputs.ton {
          system = hostSystem;
          config = nixpkgsConfig;
        };

        # codex 0.121.0 downloads a prebuilt WebRTC archive during build via
        # reqwest/rustls. On Darwin inside the Nix sandbox it needs an explicit
        # CA bundle to trust GitHub Releases.
        ton-unstable = prev.lib.recursiveUpdate tonUnstableBase {
          codex = tonUnstableBase.codex.overrideAttrs (old: {
            nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ prev.cacert ];
            env = (old.env or { }) // {
              SSL_CERT_FILE = "${prev.cacert}/etc/ssl/certs/ca-bundle.crt";
              NIX_SSL_CERT_FILE = "${prev.cacert}/etc/ssl/certs/ca-bundle.crt";
            };
          });
        };
      })
    ];

  mkSystem = import ./lib/mksystem.nix {
    inherit overlays nixpkgs inputs;
  };

  in {
#    nixosConfigurations.vm-aarch64 = mkSystem "vm-aarch64" {
#      system = "aarch64-linux";
#      user   = "ton";
#    };
#
#    nixosConfigurations.vm-intel = mkSystem "vm-intel" rec {
#      system = "x86_64-linux";
#      user   = "ton";
#    };

    nixosConfigurations.ton-machine = mkSystem "ton-machine" {
      system = "x86_64-linux";
      user = "ton";
      nixpkgsInput = inputs.nixpkgs-ton-machine;
      homeManagerInput = inputs.home-manager-ton-machine;
      specialArgs.t2Hardware = inputs.nixos-hardware;
    };
    nixosConfigurations.ton-nixos = self.nixosConfigurations.ton-machine;

    nixosConfigurations.wsl = mkSystem "wsl" {
      system = "x86_64-linux";
      user   = "ton";
      wsl    = true;
    };

    darwinConfigurations.mac-i9 = mkSystem "mac-i9" {
      system = "x86_64-darwin";
      user   = "ton";
      darwin = true;
    };

    darwinConfigurations.mac-m4 = mkSystem "mac-m4" {
      system = "aarch64-darwin";
      user   = "ton";
      darwin = true;
    };
  };
}
