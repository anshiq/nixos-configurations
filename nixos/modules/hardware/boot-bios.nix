# Legacy BIOS boot with GRUB, for machines without UEFI.
#
# The host must say which disk GRUB goes on, e.g. in hosts/<name>/default.nix:
#   boot.loader.grub.device = "/dev/sda";
# (NixOS refuses to build until it is set - that is intentional, a wrong guess
# here would leave the machine unbootable.)
#
# configuration.nix sets `boot.loader.timeout = 1`: GRUB shows its menu for
# 1s; any key stops the countdown.
{ ... }:

{
  boot.loader.grub.enable = true;
}
