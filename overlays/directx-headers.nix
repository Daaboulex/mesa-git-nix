let
  version = "1.620.2";
  isDirectxHeaders = lib: input: lib.isDerivation input && lib.getName input == "directx-headers";
in
{
  meta = {
    reason = "mesa main requires DirectX-Headers ${version} or newer while nixpkgs still ships an older one, so meson refuses the build at configure; mesa-git builds against DirectX-Headers ${version}, the release mesa's own CI moved to, until nixpkgs moves its directx-headers package to that version";
    upstream = "https://github.com/NixOS/nixpkgs/blob/nixos-unstable/pkgs/by-name/di/directx-headers/package.nix";
  };
  dropWhen = pkgs: pkgs.lib.versionAtLeast pkgs.directx-headers.version version;
  overlay =
    _final: prev:
    let
      inherit (prev) lib;
      newer =
        headers:
        headers.overrideAttrs {
          inherit version;
          src = prev.fetchFromGitHub {
            owner = "microsoft";
            repo = "DirectX-Headers";
            tag = "v${version}";
            hash = "sha256-o6FvnPSk+02/Q2Wwhmyc7y97A9OD03VEB+ybMV7jgS4=";
          };
        };
      fix =
        drv:
        drv.overrideAttrs (old: {
          buildInputs =
            assert lib.assertMsg (builtins.any (isDirectxHeaders lib) old.buildInputs) ''
              mesa-git: nixpkgs' mesa no longer takes directx-headers as a build input,
              so overlays/directx-headers.nix has nothing to replace.'';
            map (input: if isDirectxHeaders lib input then newer input else input) old.buildInputs;
        });
    in
    {
      mesa-git = fix prev.mesa-git;
      mesa-git-32 = fix prev.mesa-git-32;
      mkMesaGit = args: fix (prev.mkMesaGit args);
      mkMesaGit32 = args: fix (prev.mkMesaGit32 args);
    };
}
