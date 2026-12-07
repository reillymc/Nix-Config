# NixOS System Configuration

My NixOS system configurations. The project is broken up into `hosts` and modules. Hosts are a config set for each individual machine, while modules are reusable nix modules that are then composed into a machine config in hosts.

## Rebuilding

`sudo nixos-rebuild switch --flake ~/Projects/Nix-Config/#example`

or alternatively, rebuild directly into light mode
`sudo nixos-rebuild switch --flake ~/Projects/Nix-Config/#example --specialisation light`

Once the system is setup, the command `rebuild-switch` is added to the path for convenience. This handles rebuilding with the correct host specialisation.

## Upgrading

To upgrade dependency versions (`flake.lock`) file, run `nix flake update`.

## Switch themes

On hosts with a theme schedule, the theme switches automatically. To switch immediately, run `<hostname>-theme light` or `<hostname>-theme dark` (dark is the base system, light is a specialisation).

## Documentation

Custom options are documented within [NixOS Options](./docs/nixos-options.md) and [Home Options](./docs/home-options.md).
[NixOS Options](./docs/nixos-options.md) are configured in a host's `configuration.nix`. They define system-level configuration.
[Home Options](./docs/home-options.md) are configured in a host's `home.nix`/`<user>.nix` configuration. They define individual user configuration. They are not shared with the NixOS system configuration options (`mynixos`). When control is required across both domains, the configuration will be found in the NixOS system configuration and is passed into the home module.

### Generating docs

The following command can be used to update the docs with modified options `nix build .#docs && cp -rf result/* ./docs/ && rm result`.

### State

User and system state is persisted via [impermanence](https://github.com/nix-community/impermanence) and backed up via restic. Declare entries under `myhome.state` (per user) or `mynixos.state` (system); both are in the generated docs. The impermanence module must be imported by the host (the flake does this for all listed hosts) and backup is opt-in via `myhome.state.backup.enable`. See [hosts/example](./hosts/example) for a minimal example.

## Secrets

Secrets live in a separate private repository, consumed as a flake input (and overridden to reference the local clone directly).

## Development

[statix](https://github.com/oppiliappan/statix) is used to lint the nix code in this project. Run with `nix run nixpkgs#statix check` or `nix run nixpkgs#statix fix`

When actively iterating, use `<hostname>-build` / `<hostname>-build test` to rebuild and activate without touching the bootloader. Once ready, commit and run `<hostname>-build switch`.

## Recovery

If a host cannot boot, rebuild the boot generation from the on-disk system using a NixOS installer/recovery USB: download the [Graphical ISO image](https://nixos.org/download/#nixos-iso), [write it to a USB drive](https://nixos.org/manual/nixos/stable/#sec-booting-from-usb-linux), then boot the host from it. The example below is for `terra`; partition names and the persistence layout differ per host (see `hosts/<host>/hardware-configuration.nix`).

1. Identify the partitions. On `terra`, `nvme0n1p1` is the EFI system partition, `nvme0n1p2` is the LUKS container for `/persist`, and `nvme0n1p3` is encrypted swap (not needed here):

```sh
sudo lsblk -f
```

2. Unlock and mount `/persist` at `/mnt`. `terra` boots a tmpfs root and bind mounts `/nix` from `/persist/nix`, so the persistent volume contains the store, user home, and project checkout:

```sh
sudo cryptsetup open /dev/nvme0n1p2 cryptroot
sudo mount /dev/mapper/cryptroot /mnt
sudo mkdir -p /mnt/etc /mnt/boot
sudo touch /mnt/etc/NIXOS # marker required by nixos-enter
sudo mount /dev/nvme0n1p1 /mnt/boot
```

3. Enter the installed system and write a new boot generation. `nixos-rebuild boot` installs the generation and bootloader entry without activating it in the live environment. Ensure `~/Projects/Nix-Secrets` is cloned and the network is up; the direct `nixos-rebuild` call is used because the `<host>-build` wrapper resolves secrets from the invoking user's home:

```sh
sudo nixos-enter --root /mnt
cd /home/reilly/Projects/Nix-Config
nixos-rebuild boot --flake .#terra \
   --override-input secrets path:../Nix-Secrets \
   --no-update-lock-file
```

4. Leave the chroot, unmount, and reboot:

```sh
exit
sudo umount -R /mnt
sudo cryptsetup close cryptroot
sudo reboot
```

`slate` uses labelled partitions instead (`NIXOS_LUKS`, `NIXOS_ROOT`, `NIXOS_BOOT`) plus a separate `NIXOS_HOME` volume for `/persist/home`; mount the root and home volumes under the corresponding paths at `/mnt`. If the filesystem will not mount, check it first with `e2fsck -f` on the unlocked, unmounted device.

## Tools

- [nix-ld](https://github.com/nix-community/nix-ld): Run unpatched dynamic binaries on NixOS, [Guide](https://blog.thalheim.io/2022/12/31/nix-ld-a-clean-solution-for-issues-with-pre-compiled-executables-on-nixos/).

- [vulnix](https://github.com/nix-community/vulnix): Vulnerability (CVE) scanner for Nix/NixOS.

## Tips

- Run a program from an older nixpkgs version with e.g. `nix run github:NixOS/nixpkgs/nixos-25.11#ghostty` or `nix shell github:NixOS/nixpkgs/nixos-25.11#ghostty`. Alternatively run from unstable via `nix shell nixpkgs/nixos-unstable#ghostty`
- It is possible to build a VM from a host flake on the current or other machine for testing, e.g. `sudo nixos-rebuild build-vm --flake ./Projects/Nix-Config/#example`;
- Launch gnome settings from any DE `nix-shell -p gnome-control-center.out --run 'XDG_CURRENT_DESKTOP="gnome" gnome-control-center'`
- Check difference between persisted file system and current root: `sudo fd --one-file-system --base-directory / --type f --hidden --exclude "{tmp,etc/passwd}"`
