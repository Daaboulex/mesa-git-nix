{
  description = "Mesa-git (bleeding-edge Mesa from main) packaged for NixOS";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    std = {
      url = "github:Daaboulex/nix-packaging-standard/release";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.git-hooks.follows = "git-hooks";
    };
  };

  outputs =
    inputs@{ flake-parts, self, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      imports = [
        inputs.std.flakeModules.base
        {
          perSystem.std.option-reference = {
            "NixOS module" = ./module.nix;
          };
        }
      ];

      flake.overlays =
        let
          glueOverlay = import ./overlay.nix { inherit (inputs.std.lib) patchAssertions; };
          dir = ./overlays;
          names = if builtins.pathExists dir then builtins.attrNames (builtins.readDir dir) else [ ];
          fixOverlays = map (n: (import (dir + "/${n}")).overlay) (
            builtins.filter (n: inputs.nixpkgs.lib.hasSuffix ".nix" n) names
          );
        in
        {
          # Glue + temporary fixes -- what consumers and this flake apply.
          default = inputs.nixpkgs.lib.composeManyExtensions ([ glueOverlay ] ++ fixOverlays);
          # Glue WITHOUT fixes -- heal-overlays.sh probes dropWhen against this.
          probe = glueOverlay;
        };
      flake.nixosModules.default = import ./module.nix;

      perSystem =
        { system, ... }:
        let
          pkgs = import inputs.nixpkgs {
            inherit system;
            overlays = [ self.overlays.default ];
          };
          moduleEval =
            settings:
            inputs.std.lib.nixosModuleCheck {
              inherit (inputs) nixpkgs;
              inherit system;
              overlays = [ self.overlays.default ];
              module = ./module.nix;
              config = {
                # why: NixOS reads neither graphics package while these are off
                hardware.graphics = {
                  enable = true;
                  enable32Bit = system == "x86_64-linux";
                };
                mesa-git = {
                  enable = true;
                }
                // settings;
              };
            };
        in
        {
          packages = {
            inherit (pkgs) mesa-git;
            default = pkgs.mesa-git;
          }
          # why: nixpkgs has a 32-bit package set on x86_64 only
          // pkgs.lib.optionalAttrs (system == "x86_64-linux") {
            inherit (pkgs) mesa-git-32;
          };

          checks.renders-in-software = inputs.std.lib.inBareSession {
            inherit pkgs;
            name = "mesa-git-renders-in-software";
            nativeBuildInputs = [
              pkgs.mesa-git.llvmpipeHook
              pkgs.mesa-demos
              pkgs.vulkan-tools
            ];
            script = ''
              shows() {
                if ! grep -q "$2" "$1"; then
                  cat "$1"
                  echo "$1 does not name $2"
                  exit 1
                fi
              }
              eglinfo -B -p wayland >opengl 2>&1
              vulkaninfo --summary >vulkan 2>&1
              for api in opengl vulkan; do
                shows "$api" 'llvmpipe (LLVM'
                shows "$api" 'Mesa ${pkgs.lib.head (pkgs.lib.splitString "-" pkgs.mesa-git.version)}'
              done
              vkcube --wsi wayland --c 60
            '';
          };

          checks.computes-in-software =
            pkgs.runCommand "mesa-git-computes-in-software"
              {
                nativeBuildInputs = [ (pkgs.python3.withPackages (python: [ python.pyopencl ])) ];
                env = {
                  OCL_ICD_VENDORS = "${pkgs.mesa-git.opencl}/etc/OpenCL/vendors";
                  RUSTICL_ENABLE = "llvmpipe";
                };
              }
              ''
                export HOME=$TMPDIR XDG_CACHE_HOME=$TMPDIR
                python3 ${./tests/compute.py} '${pkgs.lib.head (pkgs.lib.splitString "-" pkgs.mesa-git.version)}'
                touch $out
              '';

          checks.module-eval-nixos = moduleEval { };
          checks.module-eval-nixos-opencl = moduleEval { opencl = true; };
          checks.module-eval-nixos-drivers = moduleEval { drivers = [ "amd" ]; };
        };
    };
}
