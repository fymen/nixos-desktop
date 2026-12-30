{
  description = "NixOS desktop and laptop";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    autolith.url = "github:lambda-symbolics/autolith";
    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";
    agent-skills-nix = {
      url = "github:Kyure-A/agent-skills-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-skills = {
      url = "github:olafkfreund/nix-skills";
      flake = false;
    };
    stylix = {
      url = "github:danth/stylix";
      inputs.nixpkgs.follows = "nixpkgs";
      # Firefox Color is disabled in config/firefox.nix; avoid its NUR input.
      inputs.nur.follows = "";
    };

    hermes-agent.url = "git+https://github.com/NousResearch/hermes-agent.git?ref=refs/tags/v1.0.1&shallow=1";

    # Pin the source archive directly to avoid GitHub API rate limits.
    codex-desktop-linux.url = "https://codeload.github.com/ilysenko/codex-desktop-linux/tar.gz/ced5b577ab24df0360959fe86a83a26b97eabfbd";

    hypruse = {
      url = "github:IlyasKhallouki/hypruse";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    emacs-overlay = {
      url  = "github:nix-community/emacs-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # CI has no real host data. Override site with a trusted private Git revision for real hosts.
    site = {
      url = "path:./checks/example";
      flake = false;
    };
  };

  outputs = inputs@{ nixpkgs, home-manager, ... }:
    let
      system = "x86_64-linux";
      project = "${inputs.site}/nixos-desktop";
      params = builtins.fromJSON (builtins.readFile "${project}/parameters.json");
      example = params.example or false;
      inherit (params) username;

      # Give each service only its file, without a dependency on the full private tree.
      site = params // {
        file = name: if example then builtins.toFile "evaluation-only" ""
          else builtins.path { path = "${inputs.site}/${name}"; };
        wallpapers = if example then "${nixpkgs.legacyPackages.${system}.wlogout}/share/wlogout/icons"
          else builtins.path {
            path = "${project}/wallpapers";
            name = "hm_wallpapers";
          };
      };
      mkHost = host: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit inputs system username host site; };
        modules = [
          ./hosts/${host}/configuration.nix
          inputs.agenix.nixosModules.default
          home-manager.nixosModules.home-manager
          {
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              backupFileExtension = "hm_backup";
              extraSpecialArgs = { inherit inputs username host site; };
              users.${username} = import ./hosts/${host}/home.nix;
            };
          }
        ] ++ nixpkgs.lib.optional (host == "desktop") inputs.stylix.nixosModules.stylix;
      };
      nixosConfigurations = {
        desktop = mkHost "desktop";
        laptop = mkHost "laptop";
      };
    in
    {
      nixosConfigurations = nixpkgs.lib.optionalAttrs (!example) nixosConfigurations;
      packages.${system}.symphony = nixpkgs.legacyPackages.${system}.callPackage ./packages/symphony.nix { };
      checks.${system} = import ./checks {
        inherit nixosConfigurations username site;
        inherit (site) cache;
        pkgs = nixpkgs.legacyPackages.${system};
      };
    };
}
