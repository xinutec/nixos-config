{
  description = "nixos-config — toolchain for the verify gate (NOT the machines' build)";

  # ┌─ WHY THIS IS IN nix/ AND NOT THE REPO ROOT ─────────────────────────────────┐
  # │ The repo root IS /etc/nixos on each host, and `nixos-rebuild` treats a root │
  # │ flake.nix as the thing to build: nixos-rebuild-ng "uses /etc/nixos/flake.   │
  # │ nix if it exists" and implies --flake. This flake provides only devShells,  │
  # │ no nixosConfigurations, so a root flake.nix would make `nixos-rebuild       │
  # │ switch` fail on every machine the moment it pulled. Keep it in a subdir.    │
  # └────────────────────────────────────────────────────────────────────────────┘
  #
  # Its outputs exist for the VERIFY GATE, not for deployment: a *pinned* nixpkgs +
  # home-manager for scripts/eval_machines.py, so a machine still on its own channel
  # is evaluated on a known revision rather than on whatever the checking machine
  # has. (The Mac that runs the fleet check has no channels at all.)
  #
  # Its LOCK also decides what the machines build from: one whose `release` is set in
  # network.nix is built, on the host and in the gate, from that release's inputs
  # below, which releases.nix reads out of flake.lock.
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    # <home-manager/nixos> is imported by base-configuration.nix, so the eval needs it
    # on NIX_PATH. Follows nixpkgs: a home-manager built against a different nixpkgs
    # than the one it is evaluated with fails on renamed options.
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The WSL hosts under wsl/ are evaluated against the pair they actually run:
    # NixOS-WSL's release branch sets options that unstable has since removed, so
    # checking it against the nixpkgs above would fail on a combination no host
    # has. Source only for NixOS-WSL: the eval needs its module path, not outputs.
    nixpkgs-wsl.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/release-26.05";
      flake = false;
    };
    # Release 26.11, for releases.nix. The channel's own tarball: a revision its
    # tests have passed, with the version `nixos-version` prints inside it.
    nixpkgs-2611.url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.zst";
    home-manager-2611 = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs-2611";
    };
  };

  outputs = { self, nixpkgs, home-manager, nixpkgs-wsl, nixos-wsl, flake-utils, ... }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = import nixpkgs { inherit system; };
      in
      {
        devShells.default = pkgs.mkShell {
          packages = [
            # python for the operational scripts (vpn-nodes-push, backup_preview),
            # with pytest for their unit tests (machines/*/test_*.py).
            (pkgs.python313.withPackages (ps: [ ps.pytest ]))
            pkgs.ruff
            pkgs.mypy
            pkgs.shellcheck # the host-side shell scripts (drill, setup)
          ];
          # The gate evaluates each machine against THESE revisions. Exported here
          # rather than passed as `-I` flags by the gate, so a manual eval from an
          # interactive `nix develop` shell resolves exactly what the gate does.
          shellHook = ''
            export NIX_PATH="nixpkgs=${nixpkgs}:home-manager=${home-manager}:nixos-wsl=${nixos-wsl}"
            export NIXPKGS_WSL="${nixpkgs-wsl}"
          '';
        };
      });
}
