{ lib, ... }:

with lib;

let
  nodeModule = types.submodule {
    options = {
      name = mkOption {
        type = types.str;
        example = "amun";
        description = "The node hostname part before '.xinutec.org' (required).";
      };

      # Safe to leave null: the WireGuard endpoint in base-configuration.nix is the
      # only reader that matters, and it takes the MASTER's ipv4.
      ipv4 = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "219.38.29.10";
        description = "The public IPv4 address of the node, or null if it has none.";
      };

      ipv6 = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "2001:41d0:2:7a85::1";
        description = "The public IPv6 address of the node, or null if it has none.";
      };

      vpn = mkOption {
        type = types.str;
        example = "10.100.0.50";
        description = "The internal VPN IPv4 address of the node (required).";
      };

      publicKey = mkOption {
        type = types.str;
        example = "9iISDdDl9g57OE+yhQMNJjAVsaBqHurf4iUjnZ9GQF4=";
        description = "The Wireguard public key of the node (required).";
      };

      externalInterface = mkOption {
        type = types.str;
        example = "eth0";
        description = "External network interface for the node (check ifconfig for the interface with the public IP address).";
      };

      oneWay = mkOption {
        type = types.bool;
        default = false;
        description = ''
          The node may initiate into the VPN, but nothing on the VPN may
          initiate toward it. Enforced by firewall rules in
          base-configuration.nix, generated for every node carrying this flag —
          so marking a node here is what creates the rules, and there is no
          second place to remember. The rules sit on the node itself, so a node
          not built from this repository enforces it with its own firewall
          (mac-mini does it with pf).

          For an exception, name it in `reachableFrom`.
        '';
      };

      reachableFrom = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "mac-mini" ];
        description = ''
          Nodes that MAY initiate toward this one-way node, by name. Everything
          not named here still cannot, so the exception is granted to a peer
          rather than to a class, and reading the node tells you who.

          Names, not addresses, and an unknown name is an eval error: a typo
          must not silently generate no rule and leave the exception looking
          granted. Only meaningful on a node with `oneWay`, since a node the VPN
          may already reach has nothing to except.

          Each name becomes an accept for that peer's VPN address in the node's
          own INPUT chain, ahead of the DROP. IPv4 only: VPN peers have no v6
          address.
        '';
      };

      isolated = mkOption {
        type = types.bool;
        default = false;
        description = ''
          The VPN may reach the node, but the node may start nothing on the VPN:
          oneWay the other way round, for a peer in someone else's hands. Every
          peer's traffic passes the master, so the master enforces it, dropping
          NEW connections from the node's address in INPUT (toward itself) and
          FORWARD (toward every other peer). Replies still pass.
          For an exception, name it in `mayReach`.
        '';
      };

      mayReach = mkOption {
        type = types.listOf (types.submodule {
          options = {
            node = mkOption { type = types.str; };
            port = mkOption { type = types.port; };
          };
        });
        default = [ ];
        example = [ { node = "isis"; port = 443; } ];
        description = ''
          The TCP services an `isolated` node may still open, each a peer's name
          and a port; everything else stays dropped. A name, not an address, and
          an unknown name is an eval error, as in `reachableFrom`.

          Each becomes an accept on the master's FORWARD chain, inserted ahead of
          the node's DROP. Only meaningful on an `isolated` node.
        '';
      };

      intermittent = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Liveness class for the fleetwatch vpn-nodes producer. A peer that comes
          and goes (phone, laptop, arcade cabinet) is expected to be down and reads
          as SKIP, not FAIL, when it has no recent handshake. Default false =
          always-on: down is a real fault and alerts. See machines/amun/vpn-nodes.nix.
        '';
      };

      # Null only for peers with no NixOS config of ours (phones, laptops); every
      # host built on base-configuration.nix must say, and it asserts so.
      site = mkOption {
        type = types.nullOr (types.enum [ "ovh" "home" ]);
        default = null;
        description = ''
          Where the host lives, which decides the resolvers it can reach
          (`sites` in network.nix). Declared, not inferred from a public IPv4:
          a proxy is how kube-dns ended up first on hosts that cannot route it.
        '';
      };

      # Null while a host still follows its own channel; to be required, like
      # `site`, once every host names one.
      release = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "26.11";
        description = ''
          The NixOS release the host is built from, one of `releases` in
          releases.nix: an exact nixpkgs and home-manager, locked in
          nix/flake.lock. base-configuration.nix refuses a build made with any
          other. Null builds from whatever the host's own channel holds.
        '';
      };

      # Set exactly on k3s nodes; base-configuration asserts that, and
      # frontdoor.nix asserts it is "frontdoor" where it is imported.
      edge = mkOption {
        type = types.nullOr (types.enum [ "frontdoor" ]);
        default = null;
        description = ''
          How a k3s node's cluster is reached from outside: the host nginx
          front door, on every k3s node.
        '';
      };
    };
  };
in {
  options.node = mkOption {
    type = nodeModule;
    description = "The current machine node configuration.";
  };
}
