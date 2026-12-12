# Rapiscan AM335x EDAQ — Buildroot Customization Repository

This repository holds **only** the Rapiscan AM335x EDAQ board customizations (`board/rapiscan/` and `configs/rapiscan_edaq_defconfig`) plus [`build.sh`](build.sh), which fetches standard upstream Buildroot and builds all target images from scratch on any clean Linux host.

---

## Quick Start

### 1. Host Prerequisites (Ubuntu / Debian)
Ensure standard Buildroot build tools and `git` (`>= 2.0.0`) are installed on a case-sensitive Linux filesystem (`~18–20 GB` free disk space for `dl/` + `output/`):

```bash
sudo apt-get update && sudo apt-get install -y \
  build-essential bc bison bzip2 ca-certificates cpio file findutils \
  flex gawk git gzip kmod libncurses5-dev libssl-dev locales patch \
  perl pkg-config python3 rsync sed tar unzip wget xz-utils
```

### 2. Clone, Configure & Build
```bash
git clone git@github.com:flyingbrids/buildroot_amx335.git
cd buildroot_amx335
./build.sh
```

What `./build.sh` does:
1. Shallow-clones upstream Buildroot commit `2fd1f6b629862f48e832d7e0379a7b48dc9eae42` into `./buildroot/` (from GitHub, with GitLab fallback).
2. Syncs `board/rapiscan/` and `configs/rapiscan_edaq_defconfig` into `./buildroot/`.
3. Applies `rapiscan_edaq_defconfig` into `./output/.config` (`O=./output`, `BR2_DL_DIR=./dl`) if not yet configured.
4. Builds `all`, writing final artifacts (`MLO`, `u-boot.img`, `zImage`, `am335x-edaq-dual-spi.dtb`, `boot.vfat`, `rootfs.tar`, `rootfs.ext4`, `sdcard.img`) to `./output/images/`.

Useful invocations:
- `./build.sh --reconfigure` — re-apply `configs/rapiscan_edaq_defconfig` before building
- `./build.sh menuconfig` — customize Buildroot options
- `./build.sh savedefconfig` — write updated minimal config back to `configs/rapiscan_edaq_defconfig`
- `./build.sh linux-rebuild all` / `./build.sh uboot-rebuild all` — rebuild kernel or U-Boot after edits
- Override directories via environment variables if desired: `BUILDROOT_DIR=... OUTPUT_DIR=... DL_DIR=... ./build.sh`

> **Note if upgrading an older in-tree `output/`:** If `./output/` already exists from before the repo was slimmed down (`output/Makefile` pointing to the removed top-level `Makefile`), clear `./output/` (keeping `./dl/`) and run `./build.sh`.

---

## Top-Level Repository Files

| Path | Purpose |
| :--- | :--- |
| `build.sh` | Bootstrap script: clones upstream Buildroot (`2fd1f6b629862f48e832d7e0379a7b48dc9eae42`), syncs `board/rapiscan/` & `configs/`, runs `rapiscan_edaq_defconfig` + `make`. |
| `.gitignore` | Excludes generated/downloaded directories (`/buildroot/`, `/output*/`, `/dl/`, `/br.log`, `*.orig`, `*.rej`, `*~`, `*.pyc`). |
| `configs/rapiscan_edaq_defconfig` | Minimal Buildroot defconfig targeting AM335x Cortex-A8 EDAQ (`arm-gnu-toolchain-11.3.rel1`, TI kernel `6.1.46`, TI U-Boot `2023.04`, `mmc-utils`, `dropbear`, `busybox`, `dosfstools`, `kmod`). |
| `board/rapiscan/` | All EDAQ board configs, DTS files, upstream patches/hashes, rootfs overlay, boot files, and packaging scripts. |
| `README.md` | This document. |

---

## Summary of Changes

1. **Slimmed, Self-Contained Buildroot Repo (No `local.mk` / No Local TI SDK Dependencies)**
   - Removed standard upstream Buildroot core files from git tracking and replaced local `local.mk` overrides (`LINUX_OVERRIDE_SRCDIR` / `UBOOT_OVERRIDE_SRCDIR`) with upstream downloads + versioned patches.
   - **Toolchain:** Downloads Arm GNU Toolchain `11.3.rel1` (`arm-gnu-toolchain-11.3.rel1-x86_64-arm-none-linux-gnueabihf.tar.xz`) from `developer.arm.com`.
   - **Linux Kernel (`6.1.46`) & U-Boot (`2023.04`):** Cloned from Texas Instruments' official GitHub mirrors pinned to TI SDK tag `09.01.00.001` (`1d4b5da681ea4d617c01a72ad18b228d7438db7a` and `d74d0993e2456e7a1d7c7d2af816f3dc5e54bf17`), with SHA-256 verification enforced (`BR2_DOWNLOAD_FORCE_CHECK_HASHES=y`).
   - Extracted only the clean functional board/driver deltas into `board/rapiscan/patches/` (excluding leftover debug `printk`/`printf` edits and `#define DEBUG`).

2. **U-Boot MMC Alias Fix (`board/rapiscan/uboot/am335x-edaq-uboot.dts`)**
   - Fixed `/aliases` to `mmc0 = &mmc1;` (SD slot) and `mmc1 = &mmc2;` (eMMC) instead of pointing both to `&mmc2`.
   - Ensures SD boots load kernel/DTB/rootfs from SD (`mmc 0`), and standalone eMMC boots (with SD removed) load from eMMC (`mmc 1`).

3. **AM335x eMMC BootROM Fixes, Auto-Partitioning, and `mmc-utils`**
   - Enabled `BR2_PACKAGE_MMC_UTILS=y` in `configs/rapiscan_edaq_defconfig` so `/usr/bin/mmc` is present on target.
   - Updated `board/rapiscan/rootfs_overlay/usr/bin/flash_emmc.sh` to:
     - Set `EXT_CSD[179]` (`PARTITION_CONFIG = 0x38`) via `mmc bootpart enable 7 0 /dev/mmcblk1` for TI BootROM user-area booting.
     - Automatically partition blank or non-compliant eMMC (`p1` starting at LBA `2048`–`1048575`, active `*`, type `0x0C` W95 FAT32 LBA; `p2` from `1050624` to end of disk, type `83`), and support `-f` / `--force-repartition` to force repartitioning an already-partitioned board.
     - Format eMMC boot FAT32 with `mkfs.vfat -a -F 32 -s 8 -S 512 -n "BOOT"` (avoiding `mkfs.fat 4.2` alignment rejection by the TI BootROM), copy `MLO` first + `sync`, update `extlinux.conf`/`uEnv.txt` root targets to `/dev/mmcblk1p2`, and preserve rootfs dotfiles (`cp -a .../.`).

4. **Static Ethernet & Boot Configuration**
   - Added `board/rapiscan/rootfs_overlay/etc/network/interfaces` (`eth0` static `192.168.0.5/24` with `pre-up /etc/network/nfs_check`) for BusyBox `ifupdown`.
   - Added `board/rapiscan/extlinux.conf` (`fdt /am335x-edaq-dual-spi.dtb`, omitting `rootfstype=ext4` so both ext4 SD and BusyBox-formatted ext2 eMMC mount cleanly), `uEnv.txt`, `post-build.sh`, and `genimage.cfg`.

---

## `board/rapiscan/` File Reference

### Top-Level Board Files & Scripts
| File | Description |
| :--- | :--- |
| `board/rapiscan/README.md` | Original technical notes covering the U-Boot DTS alias fix, initial `flash_emmc.sh` fixes, BusyBox networking, and SD-to-eMMC workflow. |
| `board/rapiscan/post-build.sh` | Buildroot post-build hook (`BR2_ROOTFS_POST_BUILD_SCRIPT`): copies `uEnv.txt` and installs `extlinux.conf` to `output/images/extlinux/extlinux.conf`. |
| `board/rapiscan/genimage.cfg` | `genimage` layout (`BR2_ROOTFS_POST_SCRIPT_ARGS`): packs `MLO`, `u-boot.img`, `zImage`, `uEnv.txt`, `am335x-edaq-dual-spi.dtb`, and `extlinux/` into `boot.vfat` (`16M`, type `0xC` bootable), and combines it with `rootfs.ext4` (`512M`, type `0x83`) into `sdcard.img`. |
| `board/rapiscan/extlinux.conf` | U-Boot `distro_bootcmd` extlinux boot entry: boots `/zImage` with `/am335x-edaq-dual-spi.dtb` and `console=ttyS0,115200n8 root=/dev/mmcblk0p2 rw rootwait`. |
| `board/rapiscan/uEnv.txt` | Legacy/fallback U-Boot environment variables (`bootpart=0:1`, `bootpartition=mmcblk0p2`, `loadaddr=0x82000000`, `fdtaddr=0x88000000`, `uenvcmd`). |

### Kernel & U-Boot Configs and Device Trees
| File | Description |
| :--- | :--- |
| `board/rapiscan/kernel/linux.config` | Full Linux `6.1.46` kernel Kconfig (`BR2_LINUX_KERNEL_CUSTOM_CONFIG_FILE`), enabling AM335x peripherals, `CONFIG_EXT4_USE_FOR_EXT2=y`, PRU remoteproc, SPI, DP83867 PHY, and `CONFIG_SND_SOC_EDAQ_MCASP` / `CONFIG_SND_SOC_PCM_EDAQ`. |
| `board/rapiscan/dts/am335x-edaq-dual-spi.dts` | Target Linux Device Tree (`BR2_LINUX_KERNEL_CUSTOM_DTS_PATH`) configuring AM335x EDAQ pinmux, `uart0`, `mmc1`/`mmc2`, `spi0`/`spi1` (`spidev`), `davinci_mdio_sw` + `dp83867` PHY (`rgmii-id`), `pruss_tm`, `tscadc`, and TPS PMIC regulators. |
| `board/rapiscan/uboot/uboot.config` | Full U-Boot `2023.04` Kconfig (`BR2_TARGET_UBOOT_CUSTOM_CONFIG_FILE`) built for `CONFIG_TARGET_AM335X_EDAQ=y` (`SYS_VENDOR="rapiscan"`, `SYS_BOARD="am335x_edaq"`, `OF_LIST="am335x-edaq-uboot"`). |
| `board/rapiscan/uboot/am335x-edaq-uboot.dts` | U-Boot Device Tree (`BR2_TARGET_UBOOT_CUSTOM_DTS_PATH`) with corrected `mmc0 = &mmc1` / `mmc1 = &mmc2` aliases, CPSW/DP83867 Ethernet, UART0, SPI0, and I2C/PMIC bindings. |

### `board/rapiscan/patches/` (Global Patch & Hash Directory)
Configured via `BR2_GLOBAL_PATCH_DIR="board/rapiscan/patches"` with `BR2_DOWNLOAD_FORCE_CHECK_HASHES=y`:

| File | Description |
| :--- | :--- |
| `patches/toolchain-external-custom/toolchain-external-custom.hash` | Official Arm SHA-256 checksum for `arm-gnu-toolchain-11.3.rel1-x86_64-arm-none-linux-gnueabihf.tar.xz`. |
| `patches/uboot/uboot.hash` | SHA-256 checksum for the `uboot-d74d0993e2456e7a1d7c7d2af816f3dc5e54bf17-git4.tar.gz` archive. |
| `patches/uboot/0001-am335x-edaq-board-support.patch` | Adds `board/rapiscan/am335x_edaq/{Kconfig,Makefile,board.c,board.h,mux.c}`, `include/configs/am335x_edaq.h`, `TARGET_AM335X_EDAQ` Kconfig wiring, `am33xx.dtsi` `spi1` alias removal, and `am335x-edaq-uboot.dtb` in `arch/arm/dts/Makefile`. |
| `patches/linux/linux.hash` | SHA-256 checksum for the `linux-1d4b5da681ea4d617c01a72ad18b228d7438db7a-git4.tar.gz` archive. |
| `patches/linux/0001-rapiscan-edaq-mcasp-and-codec.patch` | Adds custom `sound/soc/ti/edaq-mcasp.c`, `sound/soc/codecs/pcm_edaq.c`, their `Kconfig`/`Makefile` entries, and the `simple-card.c` top-level convert parse adjustment. |

### `board/rapiscan/rootfs_overlay/` (Target Root Filesystem Overlay)
Merged into `/` on the generated root filesystem (`BR2_ROOTFS_OVERLAY="board/rapiscan/rootfs_overlay"`):

| Path in `rootfs_overlay/` | Purpose |
| :--- | :--- |
| `bin/ng_edaq` | Main Rapiscan eDAQ native ARM application binary. |
| `etc/init.d/S60pru` | SysV init script that loads `am335x-pru0-fw` and `am335x-pru1-fw` via `/sys/class/remoteproc/remoteproc{1,2}`. |
| `etc/init.d/S70ng_edaq` | SysV init script that launches `/bin/ng_edaq` in the background. |
| `etc/init.d/S80webapp` | SysV init script that launches `/usr/bin/node app.js` inside `/home/root/node.js`. |
| `etc/network/interfaces` | BusyBox `ifupdown` network config setting `eth0` to static `192.168.0.5/24` (skipping reset on NFS root via `/etc/network/nfs_check`). |
| `etc/systemd/network/10-eth.network` | Reference systemd-networkd configuration for `eth0` (`192.168.0.5/24`); unused under BusyBox `init`. |
| `home/root/node.js/` | Web UI / configuration server (`app.js`, `package.json`, `package-lock.json`, `views/network_settings.ejs`, and pre-installed `node_modules/` including `express`, `ejs`, `ini`). |
| `lib/firmware/am335x-pru0-fw` | PRU core 0 acquisition firmware binary. |
| `lib/firmware/am335x-pru1-fw` | PRU core 1 acquisition firmware binary. |
| `lib/libgcc_s.so.1` | Pre-built ARM GCC runtime library required by overlay binaries. |
| `lib/libz.so.1`, `lib/libz.so.1.2.11` | Pre-built ARM zlib shared libraries. |
| `usr/bin/flash_emmc.sh` | Target script to partition/configure and flash eMMC (`/dev/mmcblk1`) from SD card (`/dev/mmcblk0`); supports `-f` / `--force-repartition`. |
| `usr/bin/node` | Pre-built ARM Node.js runtime binary for the webapp. |
| `usr/lib/libbrotli*.so*`, `libcares.so*`, `libcrypto.so.3`, `libssl.so.3`, `libicu*.so.70*`, `libstdc++.so.6*` | Pre-built ARM shared libraries required by `/usr/bin/node` and `/bin/ng_edaq`. |
