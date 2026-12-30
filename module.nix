{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.mesa-git;

  mesaPkg = if cfg.drivers == [ ] then pkgs.mesa-git else pkgs.mkMesaGit { vendors = cfg.drivers; };

  mesaPkg32 =
    if cfg.drivers == [ ] then pkgs.mesa-git-32 else pkgs.mkMesaGit32 { vendors = cfg.drivers; };
in
{
  options.mesa-git = {
    enable = lib.mkEnableOption "Mesa built from its main branch, in place of the one nixpkgs ships";

    drivers = lib.mkOption {
      type = lib.types.listOf (
        lib.types.enum [
          "amd"
          "intel"
          "nvidia"
        ]
      );
      default = [ ];
      example = [ "amd" ];
      description = ''
        GPU vendors to compile drivers for. Only the selected vendor drivers
        plus common essentials (llvmpipe, softpipe, zink, virgl, swrast,
        virtio) are built.

        Use multiple entries for multi-GPU setups (e.g. Intel iGPU + NVIDIA dGPU).
        An empty list (default) builds all drivers.
      '';
    };

    opencl = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Install Rusticl as well, the OpenCL driver of the same build, for
        64-bit programs. It takes about 1 GB more.

        Mesa offers Apple, Qualcomm Adreno and Arm Mali GPUs through it by
        itself. Any other card stays hidden until the environment variable
        `RUSTICL_ENABLE` names its driver: `radeonsi` for AMD, `iris` for
        Intel, `nouveau` for NVIDIA.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    hardware.graphics.package = lib.mkForce mesaPkg;
    hardware.graphics.package32 = lib.mkForce mesaPkg32;
    hardware.graphics.extraPackages = lib.mkIf cfg.opencl [ mesaPkg.opencl ];
  };
}
