{ patchAssertions }:
_final: prev:
let
  inherit (prev) lib;
  versionInfo = builtins.fromJSON (builtins.readFile ./version.json);
  rustDeps = lib.importJSON ./wraps.json;

  # why: the `amdgpu` entry of `_libdrm_checks` in Mesa's meson.build, which refuses an older libdrm at configure
  mesaAmdgpuLibdrmFloor = "2.4.133";

  # Build the Rust crate package cache from our wraps.json.
  #
  # Fetch each crate from the immutable static.crates.io CDN rather than the
  # crates.io/api/v1 download endpoint. That API endpoint is rate-limited and
  # returns 403 to automated CI doing bulk parallel crate downloads (issue #9);
  # the CDN is the canonical immutable store the endpoint redirects to anyway,
  # so the bytes — and thus the pinned hash — are identical. The API endpoint
  # stays on as a fallback mirror; fetchurl tries each url in turn.
  fetchDep =
    dep:
    prev.fetchurl {
      name = "${dep.pname}-${dep.version}.tar.gz";
      urls = [
        "https://static.crates.io/crates/${dep.pname}/${dep.pname}-${dep.version}.crate"
        "https://crates.io/api/v1/crates/${dep.pname}/${dep.version}/download"
      ];
      inherit (dep) hash;
    };

  # Symlink each fetched crate into the cache under the meson-expected name.
  # Keyed off the original dep record (which carries pname/version), not the
  # fetched derivation — fetchurl, unlike fetchCrate, exposes no such passthru.
  packageCacheCommand = lib.pipe rustDeps [
    (map (dep: "ln -s ${fetchDep dep} $out/${dep.pname}-${dep.version}.tar.gz"))
    (lib.concatStringsSep "\n")
  ];

  packageCache = prev.runCommand "mesa-git-rust-package-cache" { } ''
    mkdir -p $out
    ${packageCacheCommand}
  '';

  # ===========================================================================
  # Driver presets — vendor-specific + common essentials
  # ===========================================================================
  #
  # Common drivers are always included regardless of vendor selection:
  #   - llvmpipe/softpipe: software renderers (fallback, CI, headless)
  #   - zink: OpenGL-over-Vulkan (compatibility layer)
  #   - virgl: virtio-gpu for VMs
  #   - swrast (vulkan): Lavapipe software Vulkan
  #   - virtio (vulkan): virtio-gpu native context for VMs
  #
  commonGallium = [
    "llvmpipe"
    "softpipe"
    "zink"
    "virgl"
  ];
  commonVulkan = [
    "swrast"
    "virtio"
  ];

  vendorGallium = {
    amd = [
      "radeonsi"
      "r600"
      "r300"
    ];
    intel = [
      "iris"
      "crocus"
      "i915"
    ];
    nvidia = [
      "nouveau"
      "tegra"
    ];
  };

  vendorVulkan = {
    amd = [ "amd" ];
    intel = [
      "intel"
      "intel_hasvk"
    ];
    nvidia = [ "nouveau" ];
  };

  # Resolve a list of vendor names into deduplicated driver lists
  resolveDrivers =
    vendors:
    let
      gallium = lib.unique (commonGallium ++ lib.concatMap (v: vendorGallium.${v} or [ ]) vendors);
      vulkan = lib.unique (commonVulkan ++ lib.concatMap (v: vendorVulkan.${v} or [ ]) vendors);
    in
    {
      inherit gallium vulkan;
    };

  # ===========================================================================
  # Core override — applies git source + patches to any mesa derivation
  # ===========================================================================
  mesaGitOverride =
    baseMesa: chosenDrivers:
    # Floor check is value-level (per package), not set-level: a set-level assert
    # would force `prev.libdrm` during attribute-name resolution and recurse
    # infinitely through nixpkgs' by-name overlay. Both arches share this libdrm.
    assert lib.assertMsg (lib.versionAtLeast prev.libdrm.version mesaAmdgpuLibdrmFloor) ''
      mesa-git: nixpkgs libdrm ${prev.libdrm.version} is older than ${mesaAmdgpuLibdrmFloor},
      the floor mesa main's AMDGPU driver requires (_libdrm_checks in meson.build). nixos-unstable
      has shipped libdrm >= ${mesaAmdgpuLibdrmFloor} since 2026-04-27 — update your nixpkgs input.'';
    (baseMesa.override chosenDrivers).overrideAttrs (
      old:
      let
        inherit (old.passthru) galliumDrivers vulkanDrivers;

        # d3d12 produces spirv2dxil; asahi/panfrost produce cross_tools binaries.
        hasD3d12 = builtins.elem "d3d12" galliumDrivers;
        hasCrossToolDrivers =
          builtins.elem "asahi" galliumDrivers || builtins.elem "panfrost" galliumDrivers;

        # Filter outputs: remove spirv2dxil/cross_tools when their drivers aren't built
        filterOutputs =
          outputs:
          builtins.filter (
            o: (o != "spirv2dxil" || hasD3d12) && (o != "cross_tools" || hasCrossToolDrivers)
          ) outputs;

        # Filter mesonFlags: remove tool/compiler flags when cross_tools drivers aren't built
        filterMesonFlags =
          flags:
          if hasCrossToolDrivers then
            flags
          else
            builtins.filter (
              f:
              !(lib.hasPrefix "-Dtools=" f)
              && !(lib.hasPrefix "-Dinstall-mesa-clc=" f)
              && !(lib.hasPrefix "-Dinstall-precomp-compiler=" f)
            ) flags;
      in
      {
        version = "${versionInfo.version}-${builtins.substring 0 7 versionInfo.rev}";

        src = prev.fetchFromGitLab {
          domain = "gitlab.freedesktop.org";
          owner = "mesa";
          repo = "mesa";
          inherit (versionInfo) rev hash;
        };

        # nixpkgs' opencl.patch targets specific line numbers that won't match git main.
        # The underlying changes (clang-libdir option, rusticl ICD install disable) are
        # handled: clang-libdir is passed via mesonFlags, and the ICD path is reconstructed
        # in postInstall. We reapply just the functional parts via postPatch.
        patches = [ ];

        postPatch = patchAssertions + ''
          patchShebangs .

          # Replicate opencl.patch effect: use clang-libdir meson option instead of
          # the LLVM cmake query. Fail loud if the upstream pattern is gone so an
          # auto-update bump surfaces the drift instead of silently shipping a
          # broken OpenCL build.
          substituteInPlace meson.build \
            --replace-fail "dep_llvm.get_variable(cmake : 'LLVM_LIBRARY_DIR', configtool: 'libdir')" \
                           "get_option('clang-libdir')"

          present meson.options "option(" "meson.options holds Mesa's build options"
          if ! grep -qF "clang-libdir" meson.options; then
            cat ${./clang-libdir-option.meson} >> meson.options
          fi
          landed meson.options "clang-libdir" "meson.options declares clang-libdir"

          sed -i '/configure_file/,/^)/{s/install : true/install : false/}' \
            src/gallium/targets/rusticl/meson.build
          landed src/gallium/targets/rusticl/meson.build "install : false" \
            "rusticl: ICD install disabled, postInstall writes the opencl output's own with an absolute path"
        '';

        # Remove outputs that won't be populated with the selected drivers
        outputs = filterOutputs (old.outputs or [ "out" ]);

        mesonFlags = filterMesonFlags (old.mesonFlags or [ ]);

        # why: a narrowed build has no cross_tools or spirv2dxil output for nixpkgs' lines to fill
        postInstall = lib.concatStringsSep "\n" (
          lib.filter (
            line:
            (hasCrossToolDrivers || !lib.hasInfix "$cross_tools" line)
            && (hasD3d12 || !lib.hasInfix "$spirv2dxil" line)
          ) (lib.splitString "\n" old.postInstall)
        );

        doInstallCheck = true;
        nativeInstallCheckInputs = [ prev.jq ];
        installCheckPhase = ''
          runHook preInstallCheck
          shopt -s nullglob
          icds=("$out"/share/vulkan/icd.d/*.json)
          if [ "''${#icds[@]}" -ne ${toString (builtins.length vulkanDrivers)} ]; then
            echo "mesa-git: $out/share/vulkan/icd.d holds ''${#icds[@]} Vulkan ICD manifests for the ${toString (builtins.length vulkanDrivers)} Vulkan drivers built: ${lib.concatStringsSep "," vulkanDrivers}"
            exit 1
          fi
          for manifest in "''${icds[@]}" "$out"/share/vulkan/{im,ex}plicit_layer.d/*.json "$out"/share/glvnd/egl_vendor.d/*.json; do
            library=$(jq -r '(.ICD // .layer).library_path' "$manifest")
            if [ ! -f "$library" ]; then
              echo "mesa-git: $manifest names the library $library, which is not a file"
              exit 1
            fi
          done
          shopt -u nullglob
          rusticl=$(<"$opencl/etc/OpenCL/vendors/rusticl.icd")
          if [ ! -f "$rusticl" ]; then
            echo "mesa-git: the OpenCL ICD names $rusticl, which is not a file"
            exit 1
          fi
          dangling=$(find "$out" -xtype l)
          if [ -n "$dangling" ]; then
            echo "mesa-git: links in $out point at nothing: $dangling"
            exit 1
          fi
          runHook postInstallCheck
        '';

        env = (old.env or { }) // {
          MESON_PACKAGE_CACHE_DIR = packageCache;
        };

        meta = (old.meta or { }) // {
          description = "Mesa (git main) - bleeding-edge 3D graphics library";
        };
      }
    );

  narrowed =
    baseMesa:
    {
      vendors ? [ ],
      galliumDrivers ? null,
      vulkanDrivers ? null,
    }:
    let
      ofVendors = resolveDrivers vendors;
    in
    mesaGitOverride baseMesa (
      lib.optionalAttrs (vendors != [ ]) {
        galliumDrivers = ofVendors.gallium;
        vulkanDrivers = ofVendors.vulkan;
      }
      // lib.filterAttrs (_: drivers: drivers != null) { inherit galliumDrivers vulkanDrivers; }
    );

in
{
  # Default: all drivers (same as nixpkgs)
  mesa-git = mesaGitOverride prev.mesa { };
  mesa-git-32 = mesaGitOverride prev.pkgsi686Linux.mesa { };

  # Build mesa-git with only the specified vendor drivers + common essentials.
  #
  # Usage:
  #   pkgs.mkMesaGit { vendors = [ "amd" ]; }
  #   pkgs.mkMesaGit { vendors = [ "amd" "intel" ]; }  # iGPU + dGPU
  #   pkgs.mkMesaGit { galliumDrivers = [ "radeonsi" "llvmpipe" ]; vulkanDrivers = [ "amd" ]; }
  #
  mkMesaGit = narrowed prev.mesa;
  mkMesaGit32 = narrowed prev.pkgsi686Linux.mesa;

  # Expose presets and resolver for downstream modules
  mesa-git-lib = {
    inherit
      vendorGallium
      vendorVulkan
      commonGallium
      commonVulkan
      resolveDrivers
      ;
  };
}
