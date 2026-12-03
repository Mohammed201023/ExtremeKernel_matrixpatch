#!/bin/bash

set -o pipefail

abort()
{
    popd > /dev/null 2>&1 || true
    echo "-----------------------------------------------"
    echo "Kernel compilation failed! Exiting..."
    echo "-----------------------------------------------"
    exit 1
}

unset_flags()
{
    cat << EOF
Usage: $(basename "$0") [options]
Options:
    -m, --model [value]     Specify the model code of the phone
                            (beyond0lte, beyond1lte, beyond2lte, beyondx,
                             d1, d1xks, d2s, d2x, d2xks)
    -k, --ksu [Y/n]         Include KernelSU
    -r, --recovery [y/N]    Compile kernel for an Android Recovery
    -h, --help              Show this help message
EOF
}

MODEL=""
KSU_OPTION=""
RECOVERY_OPTION=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --model|-m)
            if [[ $# -lt 2 ]]; then
                echo "Error: $1 requires a value." >&2
                unset_flags
                exit 1
            fi
            MODEL="$2"
            shift 2
            ;;
        --ksu|-k)
            if [[ $# -lt 2 ]]; then
                echo "Error: $1 requires a value." >&2
                unset_flags
                exit 1
            fi
            KSU_OPTION="$2"
            shift 2
            ;;
        --recovery|-r)
            if [[ $# -lt 2 ]]; then
                echo "Error: $1 requires a value." >&2
                unset_flags
                exit 1
            fi
            RECOVERY_OPTION="$2"
            shift 2
            ;;
        --help|-h)
            unset_flags
            exit 0
            ;;
        *)
            echo "Error: Unknown option '$1'" >&2
            unset_flags
            exit 1
            ;;
    esac
done

# Validate model and define board/SoC variables before downloading toolchain
case "$MODEL" in
beyond0lte)
    BOARD=SRPRI28A016KU
    SOC=exynos9820
    ;;
beyond1lte)
    BOARD=SRPRI28B016KU
    SOC=exynos9820
    ;;
beyond2lte)
    BOARD=SRPRI17C016KU
    SOC=exynos9820
    ;;
beyondx)
    BOARD=SRPSC04B014KU
    SOC=exynos9820
    ;;
d1)
    BOARD=SRPSD26B009KU
    SOC=exynos9825
    ;;
d1xks)
    BOARD=SRPSD23A002KU
    SOC=exynos9825
    ;;
d2s)
    BOARD=SRPSC14B009KU
    SOC=exynos9825
    ;;
d2x)
    BOARD=SRPSC14C009KU
    SOC=exynos9825
    ;;
d2xks)
    BOARD=SRPSD23C002KU
    SOC=exynos9825
    ;;
*)
    echo "Error: Invalid or missing model '$MODEL'." >&2
    unset_flags
    exit 1
    ;;
esac

echo "Preparing the build environment..."

pushd "$(dirname "$0")" > /dev/null || exit 1
CORES=$(nproc)

# Define toolchain variables
CLANG_DIR="${CLANG_DIR:-$PWD/toolchain/neutron_18}"
if [[ "${USE_SYSTEM_CLANG:-0}" != "1" ]]; then
    PATH="$CLANG_DIR/bin:$PATH"

    # Check if toolchain exists
    if [[ ! -f "$CLANG_DIR/bin/clang-18" ]]; then
        echo "-----------------------------------------------"
        echo "Toolchain not found! Downloading..."
        echo "-----------------------------------------------"
        rm -rf "$CLANG_DIR"
        mkdir -p "$CLANG_DIR" || abort
        pushd "$CLANG_DIR" > /dev/null || abort
        bash <(curl -fsSL "https://raw.githubusercontent.com/Neutron-Toolchains/antman/main/antman") -S=05012024 || abort
        echo "-----------------------------------------------"
        echo "Patching toolchain..."
        echo "-----------------------------------------------"
        bash <(curl -fsSL "https://raw.githubusercontent.com/Neutron-Toolchains/antman/main/antman") --patch=glibc || abort
        echo "-----------------------------------------------"
        echo "Cleaning up..."
        popd > /dev/null || abort
    fi
fi

MAKE_ARGS=(
    LLVM=1
    LLVM_IAS=1
    ARCH=arm64
    O=out
)

RECOVERY=""
KSU=""

if [[ "${RECOVERY_OPTION,,}" == "y" ]]; then
    RECOVERY="recovery.config"
    KSU_OPTION="n"
fi

if [[ -z "$KSU_OPTION" ]]; then
    read -r -p "Include KernelSU (y/N): " KSU_OPTION
fi

if [[ "${KSU_OPTION,,}" == "y" ]]; then
    KSU="ksu.config"
fi

if [[ ! -f "drivers/kernelsu/Kconfig" ]]; then
    echo "Error: KernelSU-Next submodule is not initialized." >&2
    echo "Run: git submodule update --init --recursive" >&2
    abort
fi

rm -rf "build/out/$MODEL"
mkdir -p "build/out/$MODEL/zip/files" || abort
mkdir -p "build/out/$MODEL/zip/META-INF/com/google/android" || abort

CONFIG_FRAGMENTS=(exynos9820_defconfig "${MODEL}.config")
[[ -n "$KSU" ]] && CONFIG_FRAGMENTS+=("$KSU")
[[ -n "$RECOVERY" ]] && CONFIG_FRAGMENTS+=("$RECOVERY")

# Build kernel image
echo "-----------------------------------------------"
echo "Model: $MODEL ($SOC)"
echo "Defconfig: ${CONFIG_FRAGMENTS[*]}"

if [[ -z "$KSU" ]]; then
    echo "KSU: No"
else
    echo "KSU: Yes"
fi

if [[ -z "$RECOVERY" ]]; then
    echo "Recovery: No"
else
    echo "Recovery: Yes"
fi

echo "-----------------------------------------------"
echo "Generating configuration file..."
echo "-----------------------------------------------"
make "${MAKE_ARGS[@]}" -j"$CORES" "${CONFIG_FRAGMENTS[@]}" || abort

echo "Building kernel..."
echo "-----------------------------------------------"
make "${MAKE_ARGS[@]}" -j"$CORES" || abort

# Define constant variables
KERNEL_PATH="build/out/$MODEL/Image"
KERNEL_OFFSET=0x00008000
RAMDISK_OFFSET=0xF0000000
SECOND_OFFSET=0xF0000000
TAGS_OFFSET=0x00000100
BASE=0x10000000
CMDLINE='loop.max_part=7'
HASHTYPE=sha1
HEADER_VERSION=1
OS_PATCH_LEVEL=2025-01
OS_VERSION=14.0.0
PAGESIZE=2048
RAMDISK="build/out/$MODEL/ramdisk.cpio.gz"
OUTPUT_FILE="build/out/$MODEL/boot.img"

## Build auxiliary boot.img files
# Copy kernel to build
cp out/arch/arm64/boot/Image "build/out/$MODEL/" || abort

echo "-----------------------------------------------"
# Build dtb
if [[ "$SOC" == "exynos9820" ]]; then
    echo "Building common exynos9820 Device Tree Blob Image..."
    echo "-----------------------------------------------"
    ./toolchain/mkdtimg cfg_create "build/out/$MODEL/dtb.img" build/dtconfigs/exynos9820.cfg -d out/arch/arm64/boot/dts/exynos || abort
elif [[ "$SOC" == "exynos9825" ]]; then
    echo "Building common exynos9825 Device Tree Blob Image..."
    echo "-----------------------------------------------"
    ./toolchain/mkdtimg cfg_create "build/out/$MODEL/dtb.img" build/dtconfigs/exynos9825.cfg -d out/arch/arm64/boot/dts/exynos || abort
fi
echo "-----------------------------------------------"

# Build dtbo
echo "Building Device Tree Blob Output Image for $MODEL..."
echo "-----------------------------------------------"
./toolchain/mkdtimg cfg_create "build/out/$MODEL/dtbo.img" "build/dtconfigs/$MODEL.cfg" -d out/arch/arm64/boot/dts/samsung || abort
echo "-----------------------------------------------"

if [[ -z "$RECOVERY" ]]; then
    # Build ramdisk
    echo "Building RAMDisk..."
    echo "-----------------------------------------------"
    pushd build/ramdisk > /dev/null || abort
    find . ! -name . | LC_ALL=C sort | cpio -o -H newc -R root:root | gzip > "../out/$MODEL/ramdisk.cpio.gz" || abort
    popd > /dev/null || abort
    echo "-----------------------------------------------"

    # Create boot image
    echo "Creating boot image..."
    echo "-----------------------------------------------"
    ./toolchain/mkbootimg --base "$BASE" --board "$BOARD" --cmdline "$CMDLINE" --hashtype "$HASHTYPE" \
        --header_version "$HEADER_VERSION" --kernel "$KERNEL_PATH" --kernel_offset "$KERNEL_OFFSET" \
        --os_patch_level "$OS_PATCH_LEVEL" --os_version "$OS_VERSION" --pagesize "$PAGESIZE" \
        --ramdisk "$RAMDISK" --ramdisk_offset "$RAMDISK_OFFSET" --second_offset "$SECOND_OFFSET" \
        --tags_offset "$TAGS_OFFSET" -o "$OUTPUT_FILE" || abort

    # Build zip
    echo "Building zip..."
    echo "-----------------------------------------------"
    cp "build/out/$MODEL/boot.img" "build/out/$MODEL/zip/files/boot.img" || abort
    cp "build/out/$MODEL/dtb.img" "build/out/$MODEL/zip/files/dtb.img" || abort
    cp "build/out/$MODEL/dtbo.img" "build/out/$MODEL/zip/files/dtbo.img" || abort
    cp build/update-binary "build/out/$MODEL/zip/META-INF/com/google/android/update-binary" || abort
    cp build/updater-script "build/out/$MODEL/zip/META-INF/com/google/android/updater-script" || abort

    version=$(grep -o 'CONFIG_LOCALVERSION="[^"]*"' arch/arm64/configs/exynos9820_defconfig | head -n 1 | cut -d '"' -f 2 | tr -d '\r')
    version="${version#-}"

    if [[ "$SOC" == "exynos9825" ]]; then
        version="${version}-N10"
    else
        version="${version}-S10"
    fi

    pushd "build/out/$MODEL/zip" > /dev/null || abort
    DATE=$(date +"%d-%m-%Y_%H-%M-%S")

    if [[ -n "${ZIP_NAME:-}" ]]; then
        NAME="$ZIP_NAME"
    elif [[ -n "$KSU" ]]; then
        NAME="${version}_${MODEL}_UNOFFICIAL_KSU_${DATE}.zip"
    else
        NAME="${version}_${MODEL}_UNOFFICIAL_${DATE}.zip"
    fi
    zip -r "../$NAME" . || abort
    popd > /dev/null || abort
fi

popd > /dev/null || true
echo "Build finished successfully!"
