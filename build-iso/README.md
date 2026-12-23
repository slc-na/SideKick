# SideKick ISO Builder

Automated container-based builder to repack an official Clonezilla Live ISO into a **SideKick Live (Hybrid BIOS + UEFI) ISO**, embedding all local script modifications and **SideKick** branding from this repository (`sbin/`, `bin/`, `scripts/sbin/`, `conf/`, `setup/files/ocs/ocs-live.d/`, `start-ocs-live`, GRUB/Syslinux boot menus, and DRBL language/keyboard chooser dialogs).

## Prerequisites
* **Docker Desktop** (running) **or** **Podman** (`podman machine start`).
* An official **Clonezilla Live ISO** (Debian-based or Ubuntu-based) as the base image.

## Quick Start (Windows PowerShell)

1. Place an official Clonezilla Live ISO in `build-iso\base\` (for example, `build-iso\base\clonezilla-live-3.x.x-amd64.iso`).
2. Run from the repository root:
   ```powershell
   .\build-iso\build.ps1
   ```
3. The bootable ISO (ready for Rufus or a VM) is written to `build-iso\out\sidekick-YYYYMMDD-HHMM.iso` with default volume label **`SideKick`**.

### Useful Options

* **Specify the base ISO path directly** (without copying it into `build-iso\base\`):
  ```powershell
  .\build-iso\build.ps1 -BaseIso "D:\ISO\clonezilla-live-3.2.0-amd64.iso"
  ```
* **Fast mode for development iterations (`-Fast`, uses `zstd` compression):**
  ```powershell
  .\build-iso\build.ps1 -Fast
  ```
  *(For production USB releases, keep the default `xz` compression for the smallest size and broadest Clonezilla kernel compatibility.)*
* **Also export `filesystem.squashfs`** (can directly overwrite `live\filesystem.squashfs` on an existing Rufus USB without re-flashing):
  ```powershell
  .\build-iso\build.ps1 -ExportSquashfs
  ```
* **Customize output filename, volume label, or brand name:**
  ```powershell
  .\build-iso\build.ps1 -OutIso "build-iso\out\sidekick-v1.iso" -VolumeLabel "SIDEKICK" -BrandName "SideKick"
  ```
* **Via Git Bash / Linux:**
  ```bash
  ./build-iso/build.sh
  # Fast build with standalone squashfs export:
  COMPRESSION=zstd EXPORT_SQUASHFS=yes ./build-iso/build.sh
  ```

## Optional Boot Menu / ISO Root Customization
To supply custom bootloader configs or extra files at the ISO root (for example, `boot/grub/grub.cfg` or `syslinux/syslinux.cfg`), place them under `build-iso/iso-overlay/` matching their target path inside the ISO:
* `build-iso/iso-overlay/boot/grub/grub.cfg`
* `build-iso/iso-overlay/syslinux/syslinux.cfg`

The builder automatically replaces those files in the output ISO and updates checksum manifests (`b3sum.txt` / `md5sum.txt` / `sha256sum.txt`) when present.
