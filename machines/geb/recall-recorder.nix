# geb as a store-and-forward recorder (recall's docs/architecture.md, stage C3).
#
# geb's recorder, imported by ./configuration.nix.
#
# Why this shape:
#   - Audio is written to LOCAL segments first (60 s, capture-stamped) and
#     delivered to recalld on Isis with sha-256 receipts the uploader verifies
#     before anything counts as delivered. A network blip, a Mac outage, or a
#     recalld rollout now costs delivery latency, never audio — the streaming
#     client discards while disconnected, by documented design.
#   - The household's recording window rules: capture is off unless a person
#     opened one. audiod's window-mirror polls the control plane and maintains
#     the capture_window gate file the capture loop checks on every cycle. Isis
#     unreachable = keep the last known window, which closes at its own end; a
#     gate file that does not read is a fault, and records.
#   - The device path keeps geb's own proven shape: ffmpeg opens ALSA (the
#     card-by-NAME lesson below still applies) and audiod only pumps bytes —
#     the same our-code-out-of-the-device-path rule as before.
#
# The ingest token is geb's own line in recall-secret's INGEST_TOKENS (write-
# only, pinned to source `geb`). It lives in /var/lib/recall-secrets/env as
#   RECALL_INGEST_TOKEN=…
# placed by hand, root-owned 0600 — this repository is public.

{ config, pkgs, lib, ... }:

let
  # audiod is PINNED OUT-OF-BAND: geb evaluates channels-style (no flakes in
  # nix.conf), so the flake build happens once by hand and the out-link is the
  # GC root this module points at. To bump:
  #   sudo nix --extra-experimental-features 'nix-command flakes' \
  #     build github:xinutec/recall/<rev>#audiod --out-link /opt/audiod
  # ⚠ Read the symlink for the live revision. The pin moves out of band, so a
  # revision written here could not fail when the two disagree.
  audiod = "/opt/audiod";

  # By CARD NAME, not index — indexes move across a reboot, and one that lands on
  # an empty jack records -inf while looking healthy.
  #
  # ⚠ On any mic swap, measure the exact-zero sample fraction before trusting it.
  # A gating microphone passes every other check: it enumerates, ffmpeg opens it,
  # segments arrive, and the levels look flatteringly low. The last one gated to
  # digital zero between words (#1526).
  micDevice = "hw:CARD=Microphone,DEV=0";

  root = "/var/lib/recall";
  # recalld on Isis, a name its front door serves on the VPN only. HTTPS needs an
  # audiod built with TLS (recall 2026-09-27 onward); an older pin cannot dial it.
  isisIngest = "https://recall.xinutec.org";
  isisControl = "https://recall.xinutec.org";

  hardening = {
    NoNewPrivileges = true;
    PrivateTmp = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    ProtectKernelTunables = true;
    ProtectControlGroups = true;
    RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
    ReadWritePaths = [ root ];
  };
in
{
  systemd.tmpfiles.rules = [ "d ${root} 0750 recall-recorder audio -" ];

  users.users.recall-recorder = {
    isSystemUser = true;
    group = "audio";
  };

  # The recorder proper: ffmpeg reads ALSA, audiod segments and stamps.
  systemd.services.recall-capture = {
    description = "Record geb's microphone into capture-stamped local segments";
    wantedBy = [ "multi-user.target" ];
    after = [ "sound.target" ];
    # Not `ffmpeg`, which is 9 from 26.11 on: it dropped the ALSA option `-channels`
    # that audiod passes, and geb would record nothing. `-ch_layout` works with both.
    path = [ pkgs.ffmpeg_8 ];
    serviceConfig = hardening // {
      User = "recall-recorder";
      # ⚠ `--url` is for the HEARTBEAT, not for audio — that goes by upload.
      # Without it geb reports nothing about itself and the devices list infers
      # liveness from segments arriving, which cannot tell a paused recorder
      # from one whose microphone is dead.
      ExecStart = "${audiod}/bin/audiod capture --root ${root} --id geb --device ${micDevice} --producer alsa --url ${isisControl}";
      Restart = "always";
      RestartSec = "5s";
      # A recorder outranks whatever else the box does (recall #1330's lesson).
      Nice = -5;
      IOSchedulingClass = "best-effort";
      IOSchedulingPriority = 2;
      SupplementaryGroups = [ "audio" ];
    };
  };

  # Delivery: closed segments to recalld, receipts re-hashed. A timer, so a
  # crashed pass costs one interval. Eviction is NOT here yet — geb has disk
  # to spare and stage-B rules say only verified segments ever go, under a
  # ceiling, which arrives with the audiod eviction flag.
  systemd.services.recall-upload = {
    description = "Deliver geb's closed segments to recalld (verified receipts)";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = hardening // {
      User = "recall-recorder";
      Type = "oneshot";
      EnvironmentFile = "/var/lib/recall-secrets/env";
      ExecStart = "${audiod}/bin/audiod upload --root ${root} --url ${isisIngest} --max 500";
      Nice = 10;
      IOSchedulingClass = "idle";
    };
  };
  systemd.timers.recall-upload = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "1m"; OnUnitActiveSec = "1m"; };
  };

  # The window: poll the control plane, maintain the capture_window gate file
  # the capture loop checks. An unreachable control plane leaves the last
  # window standing.
  systemd.services.recall-window-mirror = {
    description = "Mirror the household's recording window onto geb's recorder";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    serviceConfig = hardening // {
      User = "recall-recorder";
      ExecStart = "${audiod}/bin/audiod window-mirror --root ${root} --url ${isisControl}";
      Restart = "always";
      RestartSec = "10s";
    };
  };

  environment.systemPackages = [ pkgs.alsa-utils ];
}
