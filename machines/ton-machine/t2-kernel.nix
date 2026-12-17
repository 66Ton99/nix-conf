{ lib, ... }:
{
  # Upstream nixos-hardware provides the updated 6.18 patchset and T2BCE driver stack.
  # Ensure required LUKS, T2, and virtual input modules are available in initrd.
  # uinput must exist before stage 2 starts ydotoold and xremap after switch-root.
  boot.initrd.kernelModules = [
    "dm_mod" "dm_crypt" "t2bce_core" "t2bce_vhci" "usbhid" "uinput"
  ];
  boot.kernelModules = [ "t2bce_audio" "uhid" ];

  # Keep the internal panel on the Intel iGPU through suspend/resume. On
  # MacBookPro16,1 the AMDGPU side reports a ghost eDP connector after wake.
  boot.extraModprobeConfig = ''
    options apple-gmux force_igd=y
  '';

  # The pinned T2 kernel patchset has suspend/resume callbacks, but T2 can
  # reset the Touch Bar USB device during sleep. Re-handshake on reset-resume;
  # also free the legacy plane state before the 6.18 reset callback recreates it.
  # Linux 6.18.57 can load this alternative alongside the normal button driver.
  # It binds PNP0C0C/LNXPWRBN and sends signal 38 (SIGRTMIN+4) directly to PID 1,
  # bypassing evdev grabs, GNOME and logind's HandlePowerKey=lock policy.
  # Keep the regular ACPI button driver as the sole owner, including in initrd.
  boot.blacklistedKernelModules = [ "tiny_power_button" ];
  # nixos-hardware/apple/t2 adds pm_async=off for audio and suspend. Remove it
  # to let the kernel resume independent devices in parallel, preserving the
  # rest of this host's evaluated kernel parameters.
  boot.kernelParams = lib.mkForce [
    "mem_sleep_default=deep"
    "pcie_ports=auto"
    "pm_debug_messages=1"
    "video=eDP-2:d"
    "module_blacklist=tiny_power_button"
    "intel_iommu=on"
    "iommu=pt"
    "root=fstab"
    "loglevel=4"
    "lsm=landlock,yama,bpf"
  ];

  # Log per-device suspend/resume timings to identify remaining wake latency.
  systemd.services.pm-print-times = {
    description = "Enable per-device suspend/resume timing";
    wantedBy = [ "multi-user.target" ];
    before = [ "sleep.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      printf '1\n' > /sys/power/pm_print_times
    '';
  };

  # 6.18.57 backported the button driver's platform conversion without its
  # fixed-event enumeration prerequisite. LNXPWRBN:00 otherwise has no input
  # device, so blacklisting tiny_power_button alone leaves the key inert.
  # Upstream: ab06eb9204010c61e754bf4e71ee6f554584714d.
  # On MacBookPro16,1, restore each AP's cache state as it comes online after
  # S3. The upstream v2 patch reports minutes-long resume on this model.
  boot.kernelPatches = [
    {
      name = "acpica-pci-bridge-bus-number-from-parent";
      patch = ./patches/t2-6.18/9004-acpica-pci-bridge-bus-number-from-parent.patch;
    }
    {
      name = "x86-cache-ap-resume";
      patch = ./patches/t2-6.18/9005-x86-cache-ap-resume.patch;
    }
    {
      name = "appletbdrm-reset-resume";
      patch = ./patches/t2-6.18/5003-appletbdrm-reset-resume.patch;
    }
    {
      name = "acpi-fixed-event-buttons";
      patch = ./patches/acpi-fixed-event-buttons.patch;
      structuredExtraConfig.ACPI_TINY_POWER_BUTTON = lib.kernel.no;
    }
  ];
}
