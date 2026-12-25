# What a host's `release` (network.nix) builds from: the nixpkgs and home-manager
# that nix/flake.lock names for it. To move a release to its newest commit:
# `nix flake update nixpkgs-2611 home-manager-2611 --flake path:./nix`.
let
  lock = builtins.fromJSON (builtins.readFile ./nix/flake.lock);

  # An input's tree, checked against the lock's own hash.
  tree = input:
    let l = lock.nodes.${lock.nodes.root.inputs.${input}}.locked; in
    builtins.fetchTarball {
      url =
        if l.type == "github"
        then "https://github.com/${l.owner}/${l.repo}/archive/${l.rev}.tar.gz"
        else l.url;
      sha256 = l.narHash;
    };

  releases = {
    "26.11" = {
      nixpkgs = tree "nixpkgs-2611";
      home-manager = tree "home-manager-2611";
    };
  };

  nodes = (import ./network.nix).nodes;
in
{
  inherit releases;

  # The NIX_PATH a host is built with, or "" for one still on its own channel.
  # `plan-run deploy-check` asks this of the commit it builds, and so does the
  # gate; base-configuration.nix refuses a build made with any other.
  nixPath = host:
    let release = nodes.${host}.release or null; in
    if release == null then ""
    else
      let r = releases.${release}; in
      "nixpkgs=${r.nixpkgs}:home-manager=${r.home-manager}";
}
