{
  description = "zgsld-agetty flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    zig2nix = {
      url = "github:Cloudef/zig2nix";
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
      zig2nix,
      zls-flake,
      ...
    }:
    let
      inherit (nixpkgs) lib;
      forAllSystems = lib.genAttrs (builtins.attrNames zig2nix.packages);
      zigEnv =
        system:
        zig2nix.outputs.zig-env.${system} {
          inherit nixpkgs;
          zig = zig2nix.packages.${system}.zig-0_17_1;
          zls = zls-flake.packages.${system}.zls;
        };
      overlay =
        final: prev:
        let
          env = zigEnv prev.stdenv.hostPlatform.system;
        in
        {
          inherit (env) zig zls;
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
      nixosModules = {
        zgsld-agetty =
          { lib, pkgs, ... }:
          {
            imports = [ ./nix/module.nix ];
            services.zgsld-agetty.package =
              lib.mkDefault
                self.packages.${pkgs.stdenv.hostPlatform.system}.zgsld-agetty;
          };
        default = self.nixosModules.zgsld-agetty;
      };

      packages = forAllSystems (
        system:
        let
          pkgs = import nixpkgs { inherit overlays system; };
          package = pkgs.callPackage ./nix/package.nix {
            zigPackage = (zigEnv system).package;
          };
        in
        {
          zgsld-agetty-greeter = package.override { embed-daemon = false; };
          zgsld-agetty = package;
          default = package;
        }
      );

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
          default = (zigEnv system).mkShell {
            name = "zgsld-agetty-devshell";
            nativeBuildInputs = with pkgs; [
              linux-pam
              scdoc
              (treefmtFor system).config.build.wrapper
            ];
          };
        }
      );
    };
}
