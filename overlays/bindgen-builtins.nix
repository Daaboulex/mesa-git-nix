{
  meta = {
    reason = "bindgen 0.73.2 writes size_t as an opaque array in every function clang 23 knows as a builtin, so the fwrite that Mesa's Rust shader compiler calls takes no number and the build stops; bindgen fixed it after that release";
    upstream = "https://github.com/rust-lang/rust-bindgen/pull/3510";
  };
  dropWhenBuilds =
    pkgs:
    pkgs.runCommand "bindgen-writes-builtins-with-their-types"
      { nativeBuildInputs = [ pkgs.rust-bindgen ]; }
      ''
        echo 'unsigned long strlen(const char *s);' >builtin.h
        bindgen builtin.h >builtin.rs
        cat builtin.rs
        if grep -q Opaque builtin.rs; then
          exit 1
        fi
        touch $out
      '';
  overlay =
    _final: prev:
    let
      fix =
        drv:
        drv.overrideAttrs (old: {
          env = (old.env or { }) // {
            BINDGEN_EXTRA_CLANG_ARGS = "-fno-builtin";
          };
        });
    in
    {
      mesa-git = fix prev.mesa-git;
      mesa-git-32 = fix prev.mesa-git-32;
      mkMesaGit = args: fix (prev.mkMesaGit args);
      mkMesaGit32 = args: fix (prev.mkMesaGit32 args);
    };
}
