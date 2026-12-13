{
  # homeModules.default installs the plugin with its dependencies wired up
  # (see README.md); packages.default is the plugin itself. `nix develop`
  # has the tools the justfile runs.
  description = "comin plugin for Noctalia: deploy state on the bar";

  # noctalia's binary cache, so its linter doesn't have to be compiled.
  nixConfig = {
    extra-substituters = [ "https://noctalia.cachix.org" ];
    extra-trusted-public-keys = [
      "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    # The release community-plugins' CI lints with (Arch's package), so a
    # lint that passes here passes there. Bump it when Arch does. Not
    # following nixpkgs, so the build matches noctalia's cache.
    noctalia.url = "github:noctalia-dev/noctalia/v5.7.0";
    # For noctalia.d.luau, the plugin API's type definitions. Its home is
    # official-plugins, and the community repo doesn't vendor it either.
    official-plugins = {
      url = "github:noctalia-dev/official-plugins";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      noctalia,
      official-plugins,
    }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forEachSystem = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system} system);
      definitions = "${official-plugins}/noctalia.d.luau";
    in
    {
      homeModules.default = ./nix/home-module.nix;

      packages = forEachSystem (pkgs: _: { default = pkgs.callPackage ./nix/package.nix { }; });

      devShells = forEachSystem (
        pkgs: system: {
          default = pkgs.mkShell {
            packages = [
              noctalia.packages.${system}.default
              pkgs.just
              pkgs.luau-lsp
              pkgs.lune
              pkgs.stylua
            ];
            # For `just typecheck` and luau-lsp in editors; gitignored.
            shellHook = ''
              ln -sfn ${definitions} noctalia.d.luau
            '';
          };
        }
      );

      formatter = forEachSystem (pkgs: _: pkgs.nixfmt);
    };
}
