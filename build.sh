#!/usr/bin/env bash
#
# build.sh
#
# Clones upstream Buildroot at the pinned base commit (2fd1f6b629862f48e832d7e0379a7b48dc9eae42),
# applies board/rapiscan and configs/rapiscan_edaq_defconfig, configures Buildroot, and builds all images.
#
# Usage:
#   ./build.sh                  # Clone (if needed), load rapiscan_edaq_defconfig (if needed), and build all
#   ./build.sh --reconfigure    # Re-apply rapiscan_edaq_defconfig before building
#   ./build.sh <make-target>    # e.g. ./build.sh menuconfig | savedefconfig | linux-rebuild
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

BUILDROOT_REPO="${BUILDROOT_REPO:-https://github.com/buildroot/buildroot.git}"
BUILDROOT_FALLBACK_REPO="${BUILDROOT_FALLBACK_REPO:-https://gitlab.com/buildroot.org/buildroot.git}"
BUILDROOT_COMMIT="${BUILDROOT_COMMIT:-2fd1f6b629862f48e832d7e0379a7b48dc9eae42}"
DEFCONFIG_NAME="${DEFCONFIG_NAME:-rapiscan_edaq_defconfig}"

BUILDROOT_DIR="${BUILDROOT_DIR:-${SCRIPT_DIR}/buildroot}"
OUTPUT_DIR="${OUTPUT_DIR:-${SCRIPT_DIR}/output}"
DL_DIR="${DL_DIR:-${SCRIPT_DIR}/dl}"

RECONFIGURE=0
MAKE_ARGS=()

for arg in "$@"; do
    case "${arg}" in
        -h|--help)
            sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        --reconfigure)
            RECONFIGURE=1
            ;;
        *)
            MAKE_ARGS+=("${arg}")
            ;;
    esac
done

if [ "${#MAKE_ARGS[@]}" -eq 0 ]; then
    MAKE_ARGS=("all")
fi

# 1. Clone standard upstream Buildroot at pinned commit if not present
if [ ! -f "${BUILDROOT_DIR}/Makefile" ]; then
    echo ">> Cloning upstream Buildroot (${BUILDROOT_COMMIT}) into ${BUILDROOT_DIR}..."
    mkdir -p "${BUILDROOT_DIR}"
    git -C "${BUILDROOT_DIR}" init -q
    git -C "${BUILDROOT_DIR}" remote add origin "${BUILDROOT_REPO}"
    if ! git -C "${BUILDROOT_DIR}" fetch --depth 1 origin "${BUILDROOT_COMMIT}"; then
        echo ">> Primary mirror failed, trying fallback ${BUILDROOT_FALLBACK_REPO}..."
        git -C "${BUILDROOT_DIR}" remote set-url origin "${BUILDROOT_FALLBACK_REPO}"
        git -C "${BUILDROOT_DIR}" fetch --depth 1 origin "${BUILDROOT_COMMIT}"
    fi
    git -C "${BUILDROOT_DIR}" checkout -f -q FETCH_HEAD
else
    CURRENT_HEAD="$(git -C "${BUILDROOT_DIR}" rev-parse HEAD 2>/dev/null || true)"
    if [ "${CURRENT_HEAD}" != "${BUILDROOT_COMMIT}" ]; then
        echo ">> Updating Buildroot checkout to ${BUILDROOT_COMMIT}..."
        git -C "${BUILDROOT_DIR}" fetch --depth 1 origin "${BUILDROOT_COMMIT}"
        git -C "${BUILDROOT_DIR}" checkout -f -q FETCH_HEAD
    fi
fi

# 2. Sync Rapiscan board files and defconfig into Buildroot tree
echo ">> Syncing board/rapiscan and configs/${DEFCONFIG_NAME} into ${BUILDROOT_DIR}..."
mkdir -p "${BUILDROOT_DIR}/board/rapiscan" "${BUILDROOT_DIR}/configs"
rsync -a --delete "${SCRIPT_DIR}/board/rapiscan/" "${BUILDROOT_DIR}/board/rapiscan/"
cp -f "${SCRIPT_DIR}/configs/${DEFCONFIG_NAME}" "${BUILDROOT_DIR}/configs/${DEFCONFIG_NAME}"

# 3. Configure (if .config missing or --reconfigure) and build
mkdir -p "${OUTPUT_DIR}" "${DL_DIR}"
if [ "${RECONFIGURE}" -eq 1 ] || [ ! -f "${OUTPUT_DIR}/.config" ]; then
    echo ">> Applying ${DEFCONFIG_NAME}..."
    make -C "${BUILDROOT_DIR}" O="${OUTPUT_DIR}" BR2_DL_DIR="${DL_DIR}" "${DEFCONFIG_NAME}"
fi

if [ "${MAKE_ARGS[0]}" = "savedefconfig" ]; then
    echo ">> Saving minimal defconfig to ${SCRIPT_DIR}/configs/${DEFCONFIG_NAME}..."
    make -C "${BUILDROOT_DIR}" O="${OUTPUT_DIR}" BR2_DL_DIR="${DL_DIR}" \
        savedefconfig "DEFCONFIG=${SCRIPT_DIR}/configs/${DEFCONFIG_NAME}"
else
    echo ">> Running make ${MAKE_ARGS[*]}..."
    make -C "${BUILDROOT_DIR}" O="${OUTPUT_DIR}" BR2_DL_DIR="${DL_DIR}" "${MAKE_ARGS[@]}"
fi

echo ">> Done. Output images (when built): ${OUTPUT_DIR}/images"
