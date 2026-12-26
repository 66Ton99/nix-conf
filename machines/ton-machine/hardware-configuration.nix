{ config, lib, pkgs, modulesPath, utils, ... }:
let
  cryptUnit = name: "systemd-cryptsetup@${utils.escapeSystemdPath name}";
  rootUnlock = "${cryptUnit "crypt-nixos"}.service";
in
{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [
    "xhci_pci" "nvme" "usbhid" "usb_storage" "sd_mod" "thunderbolt"
  ];
  boot.initrd.services.lvm.enable = true;
  boot.kernelModules = [ "kvm-intel" ];
  boot.kernelParams = [ "mem_sleep_default=deep" "pcie_ports=auto" "pm_debug_messages=1" "video=eDP-2:d" ];

  boot.initrd.luks.devices = {
    crypt-nixos = {
      device = "/dev/disk/by-uuid/d9daeb08-4fd7-4359-934d-47d559ba9fd7";
      crypttabExtraOpts = [ "password-cache=yes" ];
    };
    crypt-home = {
      device = "/dev/disk/by-uuid/232af13d-35f0-4770-b8d3-6c114fe788a0";
      crypttabExtraOpts = [ "password-cache=yes" ];
    };
    crypt-src = {
      device = "/dev/disk/by-uuid/07b1cd3f-81fe-4f1f-a8d1-0521a86f71ff";
      crypttabExtraOpts = [ "password-cache=yes" ];
    };
    crypt-oracle = {
      device = "/dev/disk/by-uuid/1210dc94-f2af-43d6-852f-52a8fada9cf5";
      crypttabExtraOpts = [ "password-cache=yes" ];
    };
  };

  # Finish the first unlock before the other devices query the password cache.
  # Drop-ins preserve the services created by systemd-cryptsetup-generator.
  boot.initrd.systemd.services = lib.mkMerge [
    {
      keyboard-backlight-for-unlock = {
        description = "Illuminate the Apple keyboard for LUKS unlock";
        after = [ "systemd-modules-load.service" "systemd-udev-trigger.service" ];
        before = [ "cryptsetup.target" ];
        path = [ pkgs.coreutils ];
        script = ''
          brightness=/sys/class/leds/:white:kbd_backlight/brightness
          attempt=0
          while [ "$attempt" -lt 50 ]; do
            if [ -w "$brightness" ]; then
              printf '%s\n' 1 > "$brightness" || true
              exit 0
            fi
            attempt=$((attempt + 1))
            sleep 0.1
          done

          # Some machines may not expose the Apple HID backlight in initrd.
          exit 0
        '';
        serviceConfig.Type = "oneshot";
        unitConfig.DefaultDependencies = false;
      };
    }
    (lib.listToAttrs (map (name:
      lib.nameValuePair (cryptUnit name) {
        overrideStrategy = "asDropin";
        requires =
          lib.optional (name == "crypt-nixos") "keyboard-backlight-for-unlock.service"
          ++ lib.optional (name != "crypt-nixos") rootUnlock;
        after =
          lib.optional (name == "crypt-nixos") "keyboard-backlight-for-unlock.service"
          ++ lib.optional (name != "crypt-nixos") rootUnlock;
        serviceConfig.KeyringMode = "shared";
      }
    ) [ "crypt-nixos" "crypt-home" "crypt-src" "crypt-oracle" ]))
  ];

  fileSystems."/" = {
    device = "/dev/mapper/crypt-nixos";
    fsType = "ext4";
  };
  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/b7b0b556-ecb2-48a0-9ebc-dfc3895004a0";
    fsType = "xfs";
  };
  fileSystems."/boot/efi" = {
    device = "/dev/disk/by-uuid/5F66-17ED";
    fsType = "vfat";
    options = [ "umask=0077" ];
  };
  fileSystems."/home" = {
    device = "/dev/mapper/crypt-home";
    fsType = "ext4";
    neededForBoot = true;
    options = [ "x-systemd.device-timeout=infinity" ];
  };
  fileSystems."/mnt/src" = {
    device = "/dev/mapper/crypt-src";
    fsType = "ext4";
    options = [ "x-systemd.device-timeout=infinity" ];
  };
  fileSystems."/mnt/oracle" = {
    device = "/dev/mapper/crypt-oracle";
    fsType = "ext4";
    options = [
      "rw" "nosuid" "nodev" "nofail" "x-systemd.device-timeout=30s"
    ];
  };
  # Keep the shared-home Podman path working while storing data on Oracle's root.
  fileSystems."/var/lib/containers/ton" = {
    device = "/mnt/oracle/var/lib/containers/ton";
    fsType = "none";
    options = [
      "bind" "suid" "dev"
      "x-systemd.requires-mounts-for=/mnt/oracle/var/lib/containers/ton"
    ];
  };
  swapDevices = [
    { device = "/dev/disk/by-uuid/9ade2d9f-e08f-4154-bfdb-75321e261e57"; }
  ];

  hardware.apple-t2 = {
    kernelChannel = "stable";
    enableIGPU = true;
    firmware.enable = false;
    touchId = {
      enable = true;
      bindUser = "ton";
      macosUid = 501;
      enableManualUnlock = true;
      src = /mnt/src/KaiT2en-Fedora;
    };
  };
  hardware.apple.touchBar.enable = true;
  hardware.cpu.intel.updateMicrocode = true;
  hardware.enableRedistributableFirmware = true;
  hardware.bluetooth.enable = true;
  hardware.firmware = [
    (pkgs.runCommand "macbookpro16-1-wifi-firmware" { } ''
      mkdir -p $out/lib/firmware/brcm
      cp ${./firmware/brcm}/brcmfmac4364b3-pcie.apple,bali* $out/lib/firmware/brcm/
    '')
  ];
  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
