# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{ config, pkgs, ... }:

let net = import ../../network.nix;
in {
  # vpn-nodes stays here and picade-health does not: the first reads `wg show`
  # on the WireGuard HUB, which only amun is, while the second only needs to
  # reach the cabinets — which isis does equally well over the same tunnel.
  imports = [
    ../../base-configuration.nix
    ./md-healthcheck.nix
    ./vpn-nodes.nix
    ../../k3s-dns.nix
    ../../mail-dnsbl.nix
    # The host front door (network.nix edge "frontdoor"), replacing ingress-nginx,
    # which upstream archived in March 2026.
    ../../frontdoor.nix
  ];

  # mailu's front serves SMTP and IMAP with this Secret and reads nothing else,
  # so each renewal of mail.xinutec.org is written into it (frontdoor-certs.nix).
  # cert-manager renewed it until 2026-10-04.
  frontdoor.delegations."mail.xinutec.org" = { namespace = "mailu-mailserver"; secret = "mailu-certificates"; };

  environment.systemPackages = with pkgs; [
    kubectl
    kubernetes-helm
    # ⚠ In the closure, not fetched at backup time: odin's nightly staging ssh's in
    # and runs `sqlite3 ... ".backup"` on mailu's admin DB. `nix-shell -p` would make the
    # backup depend on the binary cache — least likely to be reachable when you need
    # the backup to have run — and nix GC re-evicts it, so it never settles.
    sqlite
  ];

  # No machine-specific PUBLIC ports. The toktok container's SSH still binds
  # 0.0.0.0:2223, and the firewall is what keeps it to WireGuard.
  networking.firewall.allowedTCPPorts = [ ];

  services.k3s = {
    enable = true;
    # No explicit package: take the channel default, like isis. On this machine's
    # channel (25.05) that is 1.32.7+k3s1. It replaces a `k3s_1_32` pin that
    # nixpkgs has since removed as upstream-EOL, which is the recurring cost of
    # pinning a minor by name.
    #
    # So a channel bump IS a Kubernetes upgrade: 26.05 ships 1.35.6+k3s1, i.e.
    # 1.32 → 1.35 in one step, and k3s supports only one minor at a time. Before
    # moving this host off 25.05, pin the package explicitly and step it
    # (1.33 → 1.34 → 1.35), rebuilding at each step.
    role = "server";
    # `--secrets-encryption` has been on since 2026-09-28 (#1295). Its key lives only
    # in `server/cred/encryption-config.json`: lose that file and every Secret is
    # unreadable, which is how amun lost them all on 2026-08-31 (an empty key list,
    # restored from the datastore's bootstrap row over the file on disk).
    extraFlags =
      "--disable traefik --advertise-address ${config.node.vpn} --flannel-iface=wg0 --secrets-encryption ${config.xinutec.k3sDns.flag}";
  };

  services.nfs.server = {
    enable = true;
    exports = ''
      /export/home ${net.nodes.isis.vpn}(rw,nohide,insecure,no_subtree_check) ${net.nodes.odin.vpn}(rw,nohide,insecure,no_subtree_check)
    '';
  };

  fileSystems."/home" = {
    device = "/export/home";
    options = [ "bind" ];
  };

  virtualisation.oci-containers.containers = {
    buildfarm-server = {
      image = "toxchat/buildfarm-server";
      # Bazel buildfarm scheduler: host networking to serve the internal worker
      # cluster; trusted CI component, not a public service.
      # dev-lint: allow-oci-host-namespace a trusted CI scheduler serving the worker cluster, not a public service
      extraOptions = [ "--network=host" ];
      volumes = [
        "${config.users.users.pippijn.home}/.config/buildfarm/server.yml:/app/build_buildfarm/config.minimal.yml"
      ];
    };

   toktok = {
     image = "xinutec/toktok:latest";
     # VPN-only: bind the published SSH port to the WireGuard IP, not
     # 0.0.0.0. Docker's DNAT bypasses the host firewall, so dropping 2223
     # from allowedTCPPorts alone leaves it public — the bind IP is what
     # actually closes it. Reach it at ${config.node.vpn}:2223 over the VPN.
     ports = [ "${config.node.vpn}:2223:22" ];
     extraOptions = [
       # Docker sets no limit itself. This one leaves 8 GB to mail, k3s and
       # irssi, and lets a runaway build be killed in here instead of them.
       "--memory=24g"
       # A VPN-only Nix build container: sandboxed builds need broad privileges and
       # setuid wrappers. --privileged is the current known-working set.
       # dev-lint: allow-oci-privileged a VPN-only Nix build container; sandboxed builds need the full set
       "--privileged"
       "--tmpfs=/run"
       # setuid build wrappers (nix-daemon) live here.
       # dev-lint: allow-oci-exec-suid-tmpfs the setuid build wrappers live here
       "--tmpfs=/run/wrappers:exec,suid"
       # build actions execute from /tmp.
       # dev-lint: allow-oci-exec-suid-tmpfs build actions execute from /tmp
       "--tmpfs=/tmp:exec"
     ];
     volumes = [
       "${config.users.users.pippijn.home}/code/kubes/vps/toktok/home/.cache/clangd:/home/builder/.cache/clangd"
       "${config.users.users.pippijn.home}/code/kubes/vps/toktok/workspace:/src/workspace"
       "${config.users.users.pippijn.home}/.local/share/vscode/config:/src/workspace/.vscode"
       "${config.users.users.pippijn.home}/.local/share/vscode/server:/home/builder/.vscode-server"
       "${config.users.users.pippijn.home}/.local/share/zsh/toktok:/home/builder/.local/share/zsh"
       # Persist Claude Code state across --rm container rebuilds.
       "${config.users.users.pippijn.home}/.local/share/toktok/claude:/home/builder/.claude"
       "${config.users.users.pippijn.home}/.local/share/toktok/claude.json:/home/builder/.claude.json"
       # Persist toxxi (Tox client) state — same survival reason.
       # Includes savedata.tox (Tox identity private key) and the
       # state.json chat history.
       "${config.users.users.pippijn.home}/.local/share/toxxi:/home/builder/.local/share/toxxi"
     ];
   };
  };

  # The toktok container publishes its port on the WireGuard IP, so its
  # Docker unit must not start until wg0 exists — otherwise the bind fails
  # with "cannot assign requested address" on boot.
  systemd.services.docker-toktok = {
    after = [ "wireguard-wg0.service" ];
    requires = [ "wireguard-wg0.service" ];
    # A switch must not end the sessions inside: a change here waits for the
    # container's next restart, and `docker update` applies a limit at once.
    restartIfChanged = false;
  };
}
