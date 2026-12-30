# Options

Every option the modules of this flake declare. This file is generated from the module sources: change a description there, then run `nix run .#std-write-option-reference`.

## NixOS module

Declared in [module.nix](../module.nix).

### `mesa-git.enable`

Whether to enable Mesa built from its main branch, in place of the one nixpkgs ships.

Type: `boolean`. Default: `false`.

### `mesa-git.drivers`

GPU vendors to compile drivers for. Only the selected vendor drivers
plus common essentials (llvmpipe, softpipe, zink, virgl, swrast,
virtio) are built.

Use multiple entries for multi-GPU setups (e.g. Intel iGPU + NVIDIA dGPU).
An empty list (default) builds all drivers.

Type: `list of (one of "amd", "intel", "nvidia")`. Default: `[ ]`.

Example:

```nix
[
  "amd"
]
```

### `mesa-git.opencl`

Install Rusticl as well, the OpenCL driver of the same build, for
64-bit programs. It takes about 1 GB more.

Mesa offers Apple, Qualcomm Adreno and Arm Mali GPUs through it by
itself. Any other card stays hidden until the environment variable
`RUSTICL_ENABLE` names its driver: `radeonsi` for AMD, `iris` for
Intel, `nouveau` for NVIDIA.

Type: `boolean`. Default: `false`.
