{ config, lib, pkgs, ... }:
let
  fidoHome = "${config.users.users.ton.home}/.local/share/soft-fido2";

  softFido2Python = pkgs.python3.withPackages (pythonPackages: [
    (pythonPackages.callPackage ../../pkgs/soft-fido2.nix { })
  ]);

  initializeSoftFido2 = pkgs.writeShellScript "initialize-soft-fido2" ''
    set -eu
    ${pkgs.coreutils}/bin/install -d -m 0700 "$FIDO_HOME"
    if [ ! -s "$FIDO_HOME/platform.key" ]; then
      ${softFido2Python}/bin/python -c 'from soft_fido2.key_pair import KeyUtils; KeyUtils.create_platform_key()'
    fi
    ${pkgs.coreutils}/bin/chmod 0600 "$FIDO_HOME/platform.key"
  '';

  sudoFingerprintSuccess = pkgs.writeShellScript "sudo-fingerprint-success" ''
    printf '%s\n' 'Fingerprint scan successful.'
  '';
in
{
  system.stateVersion = "26.05";
  # This host is managed through flakes and has no root channel profile.
  nix.channel.enable = false;
  system.nixos.versionSuffix = ".3468.a70507a5bf7d";
  system.nixos.revision = "a70507a5bf7d";
  networking.hostName = "ton-machine";
  networking.networkmanager.enable = true;
  # Keep the private T2 CDC-NCM link up with IPv6 link-local for Touch ID.
  # It has no IPv4, DNS, or default route, so it cannot replace VPN networking.
  networking.networkmanager.ensureProfiles.profiles.t2-touchid = {
    connection = {
      id = "Apple T2 Touch ID";
      type = "ethernet";
      autoconnect = true;
      autoconnect-priority = 100;
    };
    "802-3-ethernet" = {
      mac-address = "AC:DE:48:00:11:22";
    };
    ipv4.method = "disabled";
    ipv6 = {
      method = "link-local";
      addr-gen-mode = "eui64";
      never-default = true;
      ignore-auto-dns = true;
    };
  };
  services.openssh.enable = true;
  time.timeZone = "Europe/Kyiv";
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.supportedLocales = [ "en_US.UTF-8/UTF-8" "uk_UA.UTF-8/UTF-8" ];
  console.keyMap = "us";

  # Allow JetBrains IDEs to watch large projects without recursive scans.
  boot.kernel.sysctl."fs.inotify.max_user_watches" = 1048576;

  boot.loader = {
    efi = {
      efiSysMountPoint = "/boot/efi";
      canTouchEfiVariables = true;
    };
    grub = {
      enable = true;
      default = "0";
      efiSupport = true;
      efiInstallAsRemovable = false;
      configurationLimit = 2;
      useOSProber = false;
      mirroredBoots = [ {
        path = "/boot";
        devices = [ "nodev" ];
        efiSysMountPoint = "/boot/efi";
        efiBootloaderId = "NixOS";
      } ];
      extraEntries = ''
        menuentry "Oracle Linux" --class gnu-linux --id oracle-linux {
          insmod part_gpt
          insmod fat
          search --no-floppy --fs-uuid --set=esp 8D79-E0BD
          chainloader ($esp)/EFI/redhat/shimx64.efi
        }
        menuentry "macOS" --class osx --id macos-t2 {
          insmod part_gpt
          insmod fat
          search --no-floppy --fs-uuid --set=esp 8D79-E0BD
          chainloader ($esp)/EFI/macos-grub/refind_x64.efi
        }
      '';
    };
    timeout = 8;
  };

  services.xserver.enable = true;
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };
  security.rtkit.enable = true;

  # Use rootless Podman for Kind, with its graphroot on the NixOS root filesystem.
  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
  };
  environment.variables.KIND_EXPERIMENTAL_PROVIDER = "podman";

  # Start Podman's rootless Docker-compatible API socket for Compose clients.
  systemd.user.sockets.podman = {
    description = "Podman API Socket";
    wantedBy = [ "sockets.target" ];
    listenStreams = [ "%t/podman/podman.sock" ];
    socketConfig.SocketMode = "0660";
  };

  security.pam.services = {
    sudo = {
      fprintAuth = true;

      # Keep fprintd's password fallback while allowing a success message
      # to run only after fingerprint authentication succeeds.
      rules.auth.fprintd.control = lib.mkForce "[success=ok default=1]";
      rules.auth.fingerprint-success = {
        order = config.security.pam.services.sudo.rules.auth.fprintd.order + 10;
        control = "[success=done default=ignore]";
        modulePath = "${config.security.pam.package}/lib/security/pam_exec.so";
        args = [ "stdout" "${sudoFingerprintSuccess}" ];
      };
    };
    su.fprintAuth = true;
    gdm-fingerprint = {
      fprintAuth = true;
      rules.auth.systemd_loadkey = {
        enable = true;
        order = 10650;
        control = "optional";
        modulePath = "${config.systemd.package}/lib/security/pam_systemd_loadkey.so";
        settings = {
          keyname = "cryptsetup";
        };
      };
    };
    gdm-autologin.rules.auth.systemd_loadkey = {
      enable = true;
      order = 10350;
      control = "optional";
      modulePath = "${config.systemd.package}/lib/security/pam_systemd_loadkey.so";
      settings = {
        keyname = "cryptsetup";
      };
    };
  };

  # Allow GDM to inherit root's kernel keyring where systemd-cryptsetup caches the LUKS passphrase
  systemd.services.display-manager.serviceConfig.KeyringMode = lib.mkForce "inherit";

  # Ensure GDM greeter enables Touch ID authentication explicitly
  programs.dconf.profiles.gdm.databases = [
    {
      settings = {
        "org/gnome/login-screen" = {
          enable-fingerprint-authentication = true;
        };
      };
    }
  ];
  services.printing.enable = true;

  # Allow user access to /dev/uhid for the virtual Touch ID FIDO2 / WebAuthn token
  services.udev.extraRules = ''
    KERNEL=="uhid", SUBSYSTEM=="misc", GROUP="ton", MODE="0660", TAG+="uaccess"
  '';

  # Touch ID Virtual FIDO2 token daemon for WebAuthn in Chrome / browsers
  systemd.user.services.touchid-fido2 = {
    description = "Touch ID Virtual FIDO2 / WebAuthn Token";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    environment = {
      FIDO_HOME = fidoHome;
      SOFT_FIDO2_DEBUG_LEVEL = "INFO";
    };
    serviceConfig = {
      ExecStartPre = "${initializeSoftFido2}";
      ExecStart = "${softFido2Python}/bin/python -m soft_fido2";
      UMask = "0077";
      Restart = "on-failure";
      RestartSec = 5;
      TimeoutStopSec = 10;
      KillMode = "mixed";
    };
  };

  # Keep the Apple T2 SMC charge limit at the requested 80% after boot.
  systemd.services.battery-charge-limit = {
    description = "Set Apple T2 battery charge limit to 80%";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-udev-trigger.service" ];
    path = with pkgs; [ coreutils findutils ];
    serviceConfig.Type = "oneshot";
    script = ''
      for attempt in $(seq 1 30); do
        attribute="$(find /sys/devices -type f -name battery_charge_limit -print -quit)"
        if [ -n "$attribute" ]; then
          printf '80\n' > "$attribute"
          exit 0
        fi
        sleep 1
      done

      echo "Apple SMC battery_charge_limit sysfs attribute was not found" >&2
      exit 1
    '';
  };

  users.groups.ton.gid = 1000;
  users.users.ton = {
    isNormalUser = true;
    uid = 1000;
    group = "ton";
    home = "/home/ton";
    createHome = false;
    description = "ton";
    extraGroups = [ "wheel" "networkmanager" "dialout" ];
    # Runtime file outside this flake: the hash is never copied into /nix/store.
    hashedPasswordFile = "/etc/nixos-secrets/ton-password-hash";
    hashedPassword = null;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPvNrWQdit5m2dQFTdbA82/S7Ydhq5aUvUzHRN6EEofU ton@ton-machine"
    ];
  };

  # Per-user paths are configured in desktop-repair.nix; GDM keeps its own environment.
  environment.localBinInPath = false;
  environment.homeBinInPath = false;
  programs.zsh = {
    enable = true;
    histFile = "$HOME/.local/state/nixos/zsh/history";
  };
  environment.systemPackages = with pkgs; [
    guake vim curl pciutils usbutils cryptsetup chromium libnotify unstable.docker-compose
  ];
  systemd.tmpfiles.rules = [
    "d /home/ton/.config/nixos 0700 ton ton -"
    "d /home/ton/.config/nixos/zsh 0700 ton ton -"
    "d /home/ton/.cache/nixos 0700 ton ton -"
    "d /home/ton/.local/share/nixos 0700 ton ton -"
    "d /var/lib/containers/ton 0700 ton ton -"
    "z /var/lib/containers/ton 0700 ton ton -"
    # Keep the existing encrypted keyrings available under this host's XDG_DATA_HOME.
    "L+ /home/ton/.local/share/nixos/keyrings - ton ton - /home/ton/.local/share/keyrings"
    "d /home/ton/.local/state/nixos 0700 ton ton -"
    "d /home/ton/.local/state/nixos/zsh 0700 ton ton -"
  ];

  # Both installations use the same swap. Resume must stay within one OS.
  systemd.targets.hibernate.enable = false;
  systemd.targets.hybrid-sleep.enable = false;
  systemd.targets.suspend-then-hibernate.enable = false;
  systemd.sleep.settings.Sleep = {
    AllowHibernation = false;
    AllowHybridSleep = false;
    AllowSuspendThenHibernate = false;
  };

  # NixOS otherwise starts and stops sleep-actions.service on every suspend,
  # even when all three hook scripts are empty. The last wake log showed its
  # stop job sitting across the same 9-second window as fprintd and Touch Bar
  # device activation. Keep the unit only when a module actually defines a
  # power-down or resume hook.
  systemd.services.sleep-actions.enable = lib.mkIf (
    config.powerManagement.powerDownCommands == ""
    && config.powerManagement.resumeCommands == ""
    && config.powerManagement.powerUpCommands == ""
  ) false;

  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    auto-optimise-store = true;
    substituters = [ "https://cache.soopy.moe" ];
    trusted-public-keys = [
      "cache.soopy.moe-1:0RZVsQeR+GOh0VQI9rvnHz55nVXkFardDqfm4+afjPo="
    ];
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };
}
