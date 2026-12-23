# SideKick Clonezilla ISO Builder

Script otomatis untuk membangun ulang **ISO Clonezilla Live (Hybrid BIOS + UEFI)** dari ISO resmi dengan memasukkan seluruh perubahan script dari repo ini (`sbin/`, `bin/`, `scripts/sbin/`, `conf/`, `setup/files/ocs/ocs-live.d/`, `start-ocs-live`, systemd hook).

## Prasyarat
* **Docker Desktop** (kondisi aktif/*running*) **atau** **Podman** (`podman machine start`).
* 1 file **ISO Clonezilla Live resmi** (Debian-based atau Ubuntu-based) sebagai base image.

## Cara Pakai Cepat (Windows PowerShell)

1. Taruh file ISO Clonezilla Live resmi ke folder `build-iso\base\` (misal `build-iso\base\clonezilla-live-3.x.x-amd64.iso`).
2. Jalankan dari root repo `d:\clonezilla`:
   ```powershell
   .\build-iso\build.ps1
   ```
3. Hasil ISO siap Rufus/VM keluar di folder `build-iso\out\sidekick-clonezilla-YYYYMMDD-HHMM.iso`.

### Opsi Berguna

* **Tentukan path ISO langsung** (tanpa copy ke `build-iso\base\`):
  ```powershell
  .\build-iso\build.ps1 -BaseIso "D:\ISO\clonezilla-live-3.2.0-amd64.iso"
  ```
* **Mode cepat untuk iterasi testing (`-Fast`, pakai kompresi `zstd`):**
  ```powershell
  .\build-iso\build.ps1 -Fast
  ```
  *(Untuk rilis final ke USB produksi, pakai default `xz` supaya ukuran paling kecil dan kompatibel dengan semua versi kernel Clonezilla Live.)*
* **Sekalian export `filesystem.squashfs`** (bisa langsung ditimpa ke `live\filesystem.squashfs` di USB yang sudah di-Rufus, tanpa perlu Rufus ulang):
  ```powershell
  .\build-iso\build.ps1 -ExportSquashfs
  ```
* **Ubah nama output / label ISO:**
  ```powershell
  .\build-iso\build.ps1 -OutIso "build-iso\out\sidekick-v1.iso" -VolumeLabel "SIDEKICK_CZ"
  ```
* **Via Git Bash / Linux:**
  ```bash
  ./build-iso/build.sh
  # atau cepat:
  COMPRESSION=zstd EXPORT_SQUASHFS=yes ./build-iso/build.sh
  ```

## Kustomisasi Menu Boot (GRUB / Syslinux) — Opsional
Jika kamu juga ingin mengubah tampilan/parameter menu bootloader ISO (misal `boot/grub/grub.cfg` atau `syslinux/syslinux.cfg`), cukup taruh file-nya di dalam `build-iso/iso-overlay/` mengikuti path di dalam ISO:
* `build-iso/iso-overlay/boot/grub/grub.cfg`
* `build-iso/iso-overlay/syslinux/syslinux.cfg`

Script akan otomatis menimpa file tersebut di dalam ISO dan memperbarui manifest checksum (`b3sum.txt` / `md5sum.txt` / `sha256sum.txt`) jika ada.
