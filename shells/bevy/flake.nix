{
  description = "Bevy engine development environment";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      rust-overlay,
    }:
    let
      supportedSystems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];

      forAllSystems =
        f:
        nixpkgs.lib.genAttrs supportedSystems (
          system:
          f (
            import nixpkgs {
              inherit system;
              overlays = [ (import rust-overlay) ];
            }
          )
        );

      mkBevyShell =
        pkgs:
        {
          rustToolchain,
          extraPackages ? [ ],
        }:
        let
          inherit (pkgs) lib stdenv;
          isLinux = stdenv.hostPlatform.isLinux;
          linuxLibs = with pkgs; [
            alsa-lib
            fontconfig
            udev
            vulkan-loader
            vulkan-tools
            libx11
            libxcursor
            libxi
            libxrandr
            libxkbcommon
            wayland
          ];
        in
        pkgs.mkShell {
          nativeBuildInputs =
            [
              rustToolchain
              pkgs.pkg-config
              pkgs.rustPlatform.bindgenHook
            ]
            ++ lib.optionals isLinux [
              pkgs.clang
              pkgs.mold
            ]
            ++ extraPackages;

          buildInputs =
            [
              pkgs.x264
            ]
            ++ lib.optionals isLinux linuxLibs;

          RUST_SRC_PATH = "${rustToolchain}/lib/rustlib/src/rust/library";
          LD_LIBRARY_PATH = lib.optionalString isLinux (lib.makeLibraryPath linuxLibs);
        };

      commonExtensions = [
        "rust-src"
        "rust-analyzer"
        "clippy"
        "rustfmt"
      ];
    in
    {
      devShells = forAllSystems (pkgs: {
        default = mkBevyShell pkgs {
          rustToolchain = pkgs.rust-bin.stable.latest.default.override {
            extensions = commonExtensions;
          };
        };

        nightly = mkBevyShell pkgs {
          rustToolchain = pkgs.rust-bin.selectLatestNightlyWith (
            toolchain:
            toolchain.default.override {
              extensions = commonExtensions;
            }
          );
        };

        wasm = mkBevyShell pkgs {
          rustToolchain = pkgs.rust-bin.stable.latest.default.override {
            extensions = commonExtensions;
            targets = [ "wasm32-unknown-unknown" ];
          };
          extraPackages = [
            pkgs.wasm-bindgen-cli
            pkgs.binaryen
          ];
        };
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt);
    };
}
