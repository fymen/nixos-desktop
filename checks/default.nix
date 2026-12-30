{ pkgs, nixosConfigurations, username, cache, site }:

let
  inherit (pkgs) lib;
  source = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.fileFilter
      (file: file.hasExt "nix" || file.hasExt "sh" || file.hasExt "py") ../.;
  };
in
import ./hosts.nix { inherit pkgs nixosConfigurations username cache source site; } // {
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
    python3 -B -m unittest discover -s checks -v
    bash checks/laptop-media.sh
    touch "$out"
  '';

  symphony-ready = pkgs.runCommand "symphony-ready" {
    nativeBuildInputs = [ pkgs.python3 ];
  } ''
    python3 -IB ${source}/checks/symphony-ready.py -v
    touch "$out"
  '';

  just-check-local = pkgs.runCommand "just-check-local" {
    nativeBuildInputs = [ pkgs.just pkgs.gitMinimal pkgs.python3 ];
  } ''
    # The recipe's shebang refers to /usr/bin/env, absent in the build sandbox.
    substitute ${../Justfile} Justfile \
      --replace-fail '#!/usr/bin/env bash' '#!${pkgs.coreutils}/bin/env bash'
    python3 -IB ${./just-check-local.py} -v
    touch "$out"
  '';
}
