# Rapiscan AM335x EDAQ Buildroot Changes

Summary of changes applied to `/home/leon/Downloads/buildroot_rapiscan_src` to support booting new Buildroot images from the SD card, flashing eMMC via `flash_emmc.sh`, and booting standalone from eMMC with static Ethernet.

---

## 1. U-Boot Device Tree (`board/rapiscan/uboot/am335x-edaq-uboot.dts`)

- **Change** (`aliases` block, lines 20–21):
  ```dts
  -		mmc0 = &mmc2;
  +		mmc0 = &mmc1;
   		mmc1 = &mmc2;
  ```
- **Why**:
  - `&mmc1` (`0x48060000`) is the MicroSD slot and `&mmc2` (`0x481d8000`) is the onboard eMMC.
  - Previously, both `mmc0` and `mmc1` aliases pointed to `&mmc2` (eMMC), which caused U-Boot to map `mmc 0` to eMMC, omit `mmc 1` (`MMC Device 1 not found`), push the SD card to `mmc 3`, and load `extlinux.conf`/kernel/DTB from eMMC even when booting from SD.
  - With `mmc0 = &mmc1;` and `mmc1 = &mmc2;`, `distro_bootcmd` probes SD (`mmc 0`) first when inserted, and falls back to eMMC (`mmc 1`) when the SD card is removed.
- **Rebuild note**: After editing this DTS, run `make uboot-rebuild all` so `MLO` and `u-boot.img` pick up the updated DTB.

---

## 2. eMMC Updater Script (`board/rapiscan/rootfs_overlay/usr/bin/flash_emmc.sh`)

- **Changes**:
  1. **AM335x BootROM FAT32 compatibility** (line 80):
     ```sh
     -mkfs.vfat -F 32 -n "BOOT" "${EMMC_BOOT}"
     +mkfs.vfat -a -F 32 -n "BOOT" "${EMMC_BOOT}"
     ```
     Buildroot builds `dosfstools` (`mkfs.fat 4.2`), which aligns FAT data structures by default. The TI AM335x BootROM rejects that aligned layout on `MMC1` and falls back to UART XMODEM (`CCCC`); passing `-a` disables the alignment.
  2. **Copy `MLO` first and skip host trash folders** (lines 95–105):
     Copies `MLO` first and runs `sync` before copying the remaining boot files, skipping `.Trash*` and `System Volume Information`.
  3. **Preserve root dotfiles on rootfs copy** (line 130):
     Changed `cp -a "${MNT_SD_ROOT}"/*` to `cp -a "${MNT_SD_ROOT}"/.`.
- **Notes**:
  - `mke2fs -F -L "rootfs" "${EMMC_ROOT}"` intentionally omits `-t ext4` because `BR2_PACKAGE_E2FSPROGS` is disabled and BusyBox `mke2fs` does not support `-t`; the kernel enables `CONFIG_EXT4_USE_FOR_EXT2=y` and mounts it cleanly.
  - `flash_emmc.sh` rewrites `root=/dev/mmcblk0p2` → `root=/dev/mmcblk1p2` in eMMC's `extlinux/extlinux.conf` and updates `uEnv.txt` (`bootpart=1:1`, `bootpartition=mmcblk1p2`).
  - If eMMC previously had a leftover GPT header (`EFI PART`) in sectors `1..33`, clear it once with `dd if=/dev/zero of=/dev/mmcblk1 bs=512 seek=1 count=33 conv=notrunc`.

---

## 3. Network Interface (`board/rapiscan/rootfs_overlay/etc/network/interfaces`)

- **Change**: Added `board/rapiscan/rootfs_overlay/etc/network/interfaces`:
  ```text
  auto lo
  iface lo inet loopback

  auto eth0
  iface eth0 inet static
  	address 192.168.0.5
  	netmask 255.255.255.0
  	gateway 192.168.0.1
  	pre-up /etc/network/nfs_check
  	wait_delay 15
  ```
- **Why**:
  - `.config` uses BusyBox `init` (`BR2_INIT_BUSYBOX=y`), where `/etc/init.d/S40network` runs `ifup -a` and reads `/etc/network/interfaces` (ignoring `etc/systemd/network/10-eth.network`).
  - `pre-up /etc/network/nfs_check` avoids resetting `eth0` when the board is booted over NFS, while assigning static `192.168.0.5/24` on SD/eMMC boots.

---

## 4. Board Boot Config & Image Packaging (`board/rapiscan/` & `.config`)

- Added `board/rapiscan/extlinux.conf`:
  ```text
  label beaglebone-buildroot
    kernel /zImage
    fdt /am335x-edaq-dual-spi.dtb
    append console=ttyS0,115200n8 root=/dev/mmcblk0p2 rw rootwait
  ```
  Explicitly specifies `fdt /am335x-edaq-dual-spi.dtb` (matching the kernel DTB output rather than relying on U-Boot `findfdt` for `am335x-edaq.dtb`) and omits `rootfstype=ext4` so both `ext4` (SD) and `ext2` (eMMC via `flash_emmc.sh`) mount cleanly.
- Added `board/rapiscan/uEnv.txt`, `board/rapiscan/post-build.sh`, and `board/rapiscan/genimage.cfg` (packaging `MLO`, `u-boot.img`, `zImage`, `uEnv.txt`, `am335x-edaq-dual-spi.dtb`, and `extlinux` into `output/images/boot.vfat` and `output/images/sdcard.img`).
- Updated `.config`:
  - `BR2_ROOTFS_POST_BUILD_SCRIPT="board/rapiscan/post-build.sh"`
  - `BR2_ROOTFS_POST_SCRIPT_ARGS="-c board/rapiscan/genimage.cfg"`

---

## 5. End-to-End Flash & Boot Workflow

1. Boot from the SD card (hold the SD boot-select button at power-on if needed so `SYSBOOT = 0x18`).
2. Run `/usr/bin/flash_emmc.sh` to copy boot and rootfs from `/dev/mmcblk0` to `/dev/mmcblk1`.
3. Run `poweroff`, remove the SD card, and **power-cycle** (do not use warm `reboot`, as AM335x only re-latches `SYSBOOT = 0x1C` on `PORz` power cycle) to boot standalone from eMMC.
