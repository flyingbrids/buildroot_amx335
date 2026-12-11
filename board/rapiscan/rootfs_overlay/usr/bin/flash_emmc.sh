#!/bin/sh
#
# flash_emmc.sh
#
# Flashes bootloader, kernel/DTB, and rootfs from SD card (/dev/mmcblk0)
# to eMMC (/dev/mmcblk1), and ensures AM335x ROM boot requirements are met:
#   - EXT_CSD[179] PARTITION_CONFIG = 0x38 (User Area boot via mmc bootpart enable 7 0)
#   - MBR partition 1 starting at sector 2048, type 0x0C (W95 FAT32 LBA), active (*)
#   - FAT32 formatted with 512B sectors, 8 sectors/cluster, MLO copied first
#   - Automatically partitions blank/non-compliant eMMC, or forces repartition with -f
#

set -e

SD_DEV="${SD_DEV:-/dev/mmcblk0}"
EMMC_DEV="${EMMC_DEV:-/dev/mmcblk1}"
FORCE_REPARTITION="${FORCE_REPARTITION:-0}"

BOOT_PART_START=2048
BOOT_PART_END=1048575
ROOT_PART_START=1050624

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Options:
  -f, --force-repartition   Wipe MBR/GPT headers and repartition ${EMMC_DEV} even if
                            valid partitions already exist (destroys all data on eMMC).
  -h, --help                Show this help message and exit.

Environment overrides:
  SD_DEV              Source SD block device (default: /dev/mmcblk0)
  EMMC_DEV            Target eMMC block device (default: /dev/mmcblk1)
  FORCE_REPARTITION   Set to 1 to force repartitioning (default: 0)
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -f|--force-repartition)
            FORCE_REPARTITION=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "ERROR: Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
    shift
done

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

unmount_emmc_partitions() {
    for part in "${EMMC_DEV}"p* "${EMMC_DEV}"; do
        if [ -e "${part}" ]; then
            umount "${part}" 2>/dev/null || true
        fi
    done
}

wait_for_emmc_partitions() {
    i=0
    while [ "${i}" -lt 20 ]; do
        if [ -b "${EMMC_BOOT}" ] && [ -b "${EMMC_ROOT}" ]; then
            return 0
        fi
        partprobe "${EMMC_DEV}" 2>/dev/null || true
        mdev -s 2>/dev/null || true
        sleep 1
        i=$((i + 1))
    done
    return 1
}

partition_is_compliant() {
    [ -b "${EMMC_BOOT}" ] && [ -b "${EMMC_ROOT}" ] || return 1

    p1_start=$(cat "/sys/class/block/${EMMC_BOOT##*/}/start" 2>/dev/null || true)
    [ "${p1_start}" = "${BOOT_PART_START}" ] || return 1

    fdisk -u -l "${EMMC_DEV}" 2>/dev/null | awk -v dev="${EMMC_BOOT}" '
        $1 == dev && $2 == "*" && ($9 == "c" || $9 == "C") { found = 1 }
        END { exit !found }
    '
}

repartition_emmc() {
    echo ">> Partitioning ${EMMC_DEV} (MBR: p1 FAT32 LBA @ ${BOOT_PART_START}, p2 Linux ext @ ${ROOT_PART_START})..."
    unmount_emmc_partitions

    # Wipe MBR, partition table, and any leftover GPT header (sectors 0..33)
    dd if=/dev/zero of="${EMMC_DEV}" bs=512 count=34 conv=notrunc status=none 2>/dev/null || \
        dd if=/dev/zero of="${EMMC_DEV}" bs=512 count=34 conv=notrunc

    # BusyBox fdisk -u (sectors):
    #   o           -> create new empty DOS partition table
    #   n,p,1,...   -> primary partition 1 (2048..1048575, ~511 MiB)
    #   t,c         -> set type to 0x0c W95 FAT32 (LBA) (auto-selects partition 1)
    #   a,1         -> mark partition 1 bootable/active (*)
    #   n,p,2,...   -> primary partition 2 (1050624..end of disk)
    #   w           -> write table and re-read partitions
    fdisk -u "${EMMC_DEV}" <<EOF
o
n
p
1
${BOOT_PART_START}
${BOOT_PART_END}
t
c
a
1
n
p
2
${ROOT_PART_START}

w
EOF

    sync
    partprobe "${EMMC_DEV}" 2>/dev/null || true
    mdev -s 2>/dev/null || true

    if ! wait_for_emmc_partitions; then
        echo "ERROR: Timed out waiting for ${EMMC_BOOT} and ${EMMC_ROOT} after partitioning!" >&2
        exit 1
    fi

    echo ">> New ${EMMC_DEV} partition table:"
    fdisk -u -l "${EMMC_DEV}"
}

echo "=========================================================="
echo "  eMMC Flasher: Updating eMMC Boot & Rootfs from SD Card  "
echo "=========================================================="

# 1. Sanity Checks
if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: This script must be run as root." >&2
    exit 1
fi

for cmd in mmc fdisk dd mkfs.vfat mke2fs sync; do
    if ! command -v "${cmd}" >/dev/null 2>&1; then
        echo "ERROR: Required command '${cmd}' not found in PATH." >&2
        exit 1
    fi
done

# Verify SD card source partitions exist
if [ ! -b "${SD_BOOT}" ] || [ ! -b "${SD_ROOT}" ]; then
    echo "ERROR: Source SD card partitions (${SD_BOOT}, ${SD_ROOT}) not found!" >&2
    exit 1
fi

# Verify eMMC whole-disk block device exists
if [ ! -b "${EMMC_DEV}" ]; then
    echo "ERROR: Destination eMMC device (${EMMC_DEV}) not found!" >&2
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

# Ensure no eMMC partitions are currently mounted
unmount_emmc_partitions

# 1b. Configure eMMC EXT_CSD[179] PARTITION_CONFIG for AM335x ROM User-Area boot
echo ">> Enabling eMMC User Area boot configuration (EXT_CSD[179] = 0x38)..."
mmc bootpart enable 7 0 "${EMMC_DEV}"
PART_CFG=$(mmc extcsd read "${EMMC_DEV}" | grep -i "PARTITION_CONFIG" || true)
echo "   - ${PART_CFG:-PARTITION_CONFIG updated via mmc bootpart enable 7 0}"

# 1c. Repartition eMMC if forced, unpartitioned, or non-compliant
if [ "${FORCE_REPARTITION}" = "1" ]; then
    echo ">> Force repartition enabled (-f / --force-repartition)."
    repartition_emmc
elif [ ! -b "${EMMC_BOOT}" ] || [ ! -b "${EMMC_ROOT}" ]; then
    echo ">> eMMC partitions (${EMMC_BOOT}, ${EMMC_ROOT}) not found; initializing new partition table..."
    repartition_emmc
elif ! partition_is_compliant; then
    echo ">> Existing eMMC partition layout is non-compliant (expected p1 start=${BOOT_PART_START}, boot=*, type=0x0C); repartitioning..."
    repartition_emmc
else
    echo ">> Existing eMMC partition table is valid (preserving layout; pass -f to force repartition)."
fi

# 2. Format eMMC Partitions
echo ">> Formatting eMMC partitions..."
echo "   - Formatting boot partition (${EMMC_BOOT}) with FAT32 (512B sector, 8 sectors/cluster)..."
mkfs.vfat -a -F 32 -s 8 -S 512 -n "BOOT" "${EMMC_BOOT}"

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
