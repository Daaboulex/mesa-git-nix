let
  deleted = "gfxstream";
in
{
  meta = {
    reason = "mesa main deleted its gfxstream Vulkan driver, which nixpkgs still lists for the release it packages, so meson refuses the driver list at configure";
    upstream = "https://gitlab.freedesktop.org/mesa/mesa/-/commit/bdeb6015364912cc72c07b94abd845f8c80378ee";
  };
  dropWhen = pkgs: !builtins.elem deleted pkgs.mesa.vulkanDrivers;
  overlay =
    _final: prev:
    let
      fix = drv: drv.override { vulkanDrivers = prev.lib.remove deleted drv.vulkanDrivers; };
      fixUnlessNamed =
        make: args: if args.vulkanDrivers or null == null then fix (make args) else make args;
    in
    {
      mesa-git = fix prev.mesa-git;
      mesa-git-32 = fix prev.mesa-git-32;
      mkMesaGit = fixUnlessNamed prev.mkMesaGit;
      mkMesaGit32 = fixUnlessNamed prev.mkMesaGit32;
    };
}
