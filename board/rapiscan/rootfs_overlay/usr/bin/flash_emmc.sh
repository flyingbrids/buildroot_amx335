#!/bin/sh
#
# flash_emmc.sh
#
# Updates bootloader artifacts and rootfs on existing eMMC partitions from the SD card.
# Assumes eMMC partitions (/dev/mmcblk1p1 and /dev/mmcblk1p2) are already partitioned.
# Does NOT touch or modify the partition table (MBR).
#

set -e

SD_DEV="${SD_DEV:-/dev/mmcblk0}"
EMMC_DEV="${EMMC_DEV:-/dev/mmcblk1}"

SD_BOOT="${SD_DEV}p1"
SD_ROOT="${SD_DEV}p2"
EMMC_BOOT="${EMMC_DEV}p1"
EMMC_ROOT="${EMMC_DEV}p2"

MNT_BASE="/tmp/emmc_update_mount"
MNT_SD_BOOT="${MNT_BASE}/sd_boot"
MNT_SD_ROOT="${MNT_BASE}/sd_root"
MNT_EMMC_BOOT="${MNT_BASE}/emmc_boot"
MNT_EMMC_ROOT="${MNT_BASE}/emmc_root"

cleanup() {
    echo ""
    echo ">> Cleaning up mounts..."
    sync 2>/dev/null || true
    umount "${MNT_SD_BOOT}" 2>/dev/null || true
    umount "${MNT_EMMC_BOOT}" 2>/dev/null || true
    umount "${MNT_SD_ROOT}" 2>/dev/null || true
    umount "${MNT_EMMC_ROOT}" 2>/dev/null || true
    rm -rf "${MNT_BASE}" 2>/dev/null || true
}

trap cleanup EXIT INT TERM

echo "=========================================================="
echo "  eMMC Updater: Replacing Boot & Rootfs from SD Card     "
echo "  (Preserves existing partition table)                    "
echo "=========================================================="

# 1. Sanity Checks
if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: This script must be run as root." >&2
    exit 1
fi

# Verify SD card source partitions exist
if [ ! -b "${SD_BOOT}" ] || [ ! -b "${SD_ROOT}" ]; then
    echo "ERROR: Source SD card partitions (${SD_BOOT}, ${SD_ROOT}) not found!" >&2
    exit 1
fi

# Verify eMMC destination partitions already exist
if [ ! -b "${EMMC_BOOT}" ] || [ ! -b "${EMMC_ROOT}" ]; then
    echo "ERROR: Destination eMMC partitions (${EMMC_BOOT}, ${EMMC_ROOT}) not found!" >&2
    echo "Please ensure /dev/mmcblk1 has existing partitions." >&2
    exit 1
fi

# Ensure running root is NOT on eMMC
CURRENT_ROOT=$(mount | grep ' on / ' | awk '{print $1}')
case "${CURRENT_ROOT}" in
    ${EMMC_DEV}*)
        echo "ERROR: The system root (/) is currently running on ${CURRENT_ROOT}!" >&2
        echo "Cannot update the active eMMC system. Please boot from SD card or NFS." >&2
        exit 1
        ;;
esac

# Ensure target eMMC partitions are not currently mounted
umount "${EMMC_BOOT}" 2>/dev/null || true
umount "${EMMC_ROOT}" 2>/dev/null || true

# 2. Format eMMC Partitions (Replaces filesystem contents, does NOT repartition)
echo ">> Clearing old data on eMMC partitions..."
echo "   - Formatting boot partition (${EMMC_BOOT}) with FAT32..."
mkfs.vfat -a -F 32 -n "BOOT" "${EMMC_BOOT}"

echo "   - Formatting rootfs partition (${EMMC_ROOT}) with Linux ext filesystem..."
mke2fs -F -L "rootfs" "${EMMC_ROOT}"

# 3. Mount Boot Partitions
echo ">> Creating temporary mount points..."
mkdir -p "${MNT_SD_BOOT}" "${MNT_EMMC_BOOT}" "${MNT_SD_ROOT}" "${MNT_EMMC_ROOT}"

echo ">> Mounting Boot partitions..."
mount -t vfat "${SD_BOOT}" "${MNT_SD_BOOT}"
mount -t vfat "${EMMC_BOOT}" "${MNT_EMMC_BOOT}"

# 4. Copy Boot Files from SD Card to eMMC
echo ">> Copying new bootloader & kernel files (MLO, u-boot.img, zImage, DTBs)..."
if [ -f "${MNT_SD_BOOT}/MLO" ]; then
    cp "${MNT_SD_BOOT}/MLO" "${MNT_EMMC_BOOT}/MLO"
    sync
fi
for item in "${MNT_SD_BOOT}"/*; do
    name=$(basename "${item}")
    case "${name}" in
        MLO|.Trash*|"System Volume Information") continue ;;
    esac
    cp -r "${item}" "${MNT_EMMC_BOOT}/"
done

# Update boot configs for eMMC rootfs
if [ -f "${MNT_EMMC_BOOT}/extlinux/extlinux.conf" ]; then
    echo ">> Updating extlinux.conf root target to ${EMMC_ROOT}..."
    sed -i "s|root=/dev/mmcblk0p2|root=${EMMC_ROOT}|g" "${MNT_EMMC_BOOT}/extlinux/extlinux.conf"
fi

if [ -f "${MNT_EMMC_BOOT}/uEnv.txt" ]; then
    echo ">> Updating uEnv.txt root target to ${EMMC_ROOT}..."
    sed -i 's|bootpart=0:1|bootpart=1:1|g' "${MNT_EMMC_BOOT}/uEnv.txt"
    sed -i "s|bootpartition=mmcblk0p2|bootpartition=${EMMC_ROOT##*/}|g" "${MNT_EMMC_BOOT}/uEnv.txt"
fi

sync
umount "${MNT_SD_BOOT}"
umount "${MNT_EMMC_BOOT}"
echo ">> Boot partition update complete."

# 5. Copy Rootfs from SD Card to eMMC
echo ">> Mounting Rootfs partitions..."
mount "${SD_ROOT}" "${MNT_SD_ROOT}"
mount "${EMMC_ROOT}" "${MNT_EMMC_ROOT}"

echo ">> Copying rootfs files from SD card to eMMC..."
cp -a "${MNT_SD_ROOT}"/. "${MNT_EMMC_ROOT}/"

# Ensure runtime mountpoint directories exist
for dir in proc sys dev tmp run mnt media srv etc/network; do
    mkdir -p "${MNT_EMMC_ROOT}/${dir}"
done
chmod 1777 "${MNT_EMMC_ROOT}/tmp"

sync
umount "${MNT_SD_ROOT}"
umount "${MNT_EMMC_ROOT}"
echo ">> Rootfs update complete."

echo "=========================================================="
echo " SUCCESS: eMMC flash updated with new boot & rootfs!      "
echo "=========================================================="
echo "To boot from updated eMMC:"
echo "  1. Halt/power off the board (run: 'poweroff' or 'halt')."
echo "  2. Eject/remove the MicroSD card."
echo "  3. Power on the board."
