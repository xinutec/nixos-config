# The mail filter's blocklist lookups, asked of each list's own servers. The
# lists refuse the big public resolvers CoreDNS forwards to (k3s-dns.nix), and a
# refusal reads as "not listed": the filter ran without them, and said nothing.
#
# unbound resolves from the root, for the pods alone. CoreDNS sends it these
# zones and nothing else, so when it is down only the lists go unanswered.
{ lib, ... }:

let
  net = import ./network.nix;
  # cni0's address: the node, as its pods see it.
  node = "10.42.0.1";

  # Every `rbl` in `rspamadm configdump rbl`, in mailu's rspamd, but
  # ix.dnsbl.manitu.net: its servers are gone, and a public resolver says so at
  # once where unbound waits for them, with the mail.
  zones = [
    "bip.virusfree.cz"
    "bl.blocklist.de"
    "bl.ipv6.spameatingmonkey.net"
    "bl.score.senderscore.com"
    "bl.spameatingmonkey.net"
    "dbl.spamhaus.org"
    "dwl.dnswl.org"
    "ebl.msbl.org"
    "email.rspamd.com"
    "fresh15.spameatingmonkey.net"
    "hashbl.surbl.org"
    "list.dnswl.org"
    "multi.surbl.org"
    "multi.uribl.com"
    "rep.mailspike.net"
    "uribl.rspamd.com"
    "uribl.spameatingmonkey.net"
    "zen.spamhaus.org"
  ];
in
{
  services.unbound = {
    enable = true;
    # The host keeps its own resolvers; this serves the pods.
    resolveLocalQueries = false;
    settings.server = {
      interface = [ node ];
      # k3s makes cni0 after unbound has started.
      ip-freebind = true;
      access-control = [ "${net.cluster} allow" ];
    };
  };

  networking.firewall.interfaces.cni0 = {
    allowedUDPPorts = [ 53 ];
    allowedTCPPorts = [ 53 ];
  };

  # CoreDNS imports `*.server` from this ConfigMap and reloads when it changes.
  services.k3s.manifests.coredns-custom.content = {
    apiVersion = "v1";
    kind = "ConfigMap";
    metadata = { name = "coredns-custom"; namespace = "kube-system"; };
    data."dnsbl.server" = ''
      ${lib.concatMapStringsSep " " (z: "${z}:53") zones} {
          errors
          forward . ${node}
          cache 300
      }
    '';
  };
}
