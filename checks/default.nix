{ pkgs, nixosConfigurations, username, cache }:

let
  inherit (pkgs) lib;
  source = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.fileFilter
      (file: file.hasExt "nix" || file.hasExt "sh" || file.hasExt "py") ../.;
  };
in
import ./hosts.nix { inherit pkgs nixosConfigurations username cache; } // {
  syntax = pkgs.runCommand "source-syntax" {
    nativeBuildInputs = [ pkgs.python3 ];
  } ''
    cd ${source}
    shopt -s globstar dotglob nullglob
    for file in **/*.nix; do
      ${pkgs.nix}/bin/nix-instantiate --store dummy:// --parse -- "$file" >/dev/null
    done
    for file in **/*.sh; do
      bash -n -- "$file"
    done
    python3 -I -X pycache_prefix="$TMPDIR/pycache" -m compileall -q .
    touch "$out"
  '';

  laptop-network = pkgs.runCommand "laptop-network" {
    nativeBuildInputs = [ pkgs.python3 ];
  } ''
    cd ${source}
    python3 -B -m unittest discover -s checks
    bash checks/laptop-media.sh
    touch "$out"
  '';
}
