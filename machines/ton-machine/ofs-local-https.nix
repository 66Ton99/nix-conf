{ pkgs, ... }:
{
  networking.extraHosts = ''
    127.0.0.1 login-portal.ofsc.team web.ofsc.team frontend.ofsc.team api.ofsc.team fusion.ofsc.team
  '';

  systemd.sockets.ofs-kind-https = {
    description = "OFS kind local HTTPS socket";
    wantedBy = [ "sockets.target" ];
    listenStreams = [ "127.0.0.1:443" ];
    socketConfig.NoDelay = true;
  };

  systemd.services.ofs-kind-https = {
    description = "OFS kind local HTTPS proxy";
    requires = [ "ofs-kind-https.socket" ];
    after = [ "ofs-kind-https.socket" ];
    serviceConfig = {
      ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd 127.0.0.1:8443";
      User = "ton";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
    };
  };
}
