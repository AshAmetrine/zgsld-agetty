{
  description = "zgsld-agetty flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zig-overlay = {
      url = "github:mitchellh/zig-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zls-flake = {
      url = "github:zigtools/zls/0.17.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      treefmt-nix,
      zig-overlay,
      zls-flake,
      ...
    }:
    let
      inherit (nixpkgs) lib;
      forAllSystems = lib.genAttrs lib.systems.flakeExposed;
      overlay =
        final: prev:
        let
          system = prev.stdenv.hostPlatform.system;
        in
        {
          zls = zls-flake.packages.${system}.zls;
          zig = zig-overlay.packages.${system}."0.17.0";
        };
      overlays = [ overlay ];
      treefmtFor =
        system:
        let
          pkgs = import nixpkgs { inherit overlays system; };
        in
        treefmt-nix.lib.evalModule pkgs {
          projectRootFile = "flake.nix";
          programs.zig.enable = true;
          programs.zig.package = pkgs.zig;
          programs.nixfmt.enable = true;
        };
    in
    {
      formatter = forAllSystems (system: (treefmtFor system).config.build.wrapper);

      checks = forAllSystems (system: {
        formatting = (treefmtFor system).config.build.check self;
      });

      devShells = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit overlays system; };
        in
        {
          default = pkgs.mkShell {
            name = "zgsld-agetty-devshell";
            packages = with pkgs; [
              zig
              zls
              linux-pam
              (treefmtFor system).config.build.wrapper
            ];
          };
        }
      );
    };
}
