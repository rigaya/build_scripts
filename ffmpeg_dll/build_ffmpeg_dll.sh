#!/bin/bash
#MSYS2用ffmpeg dllビルドスクリプト
#Visual Studioへの環境変数を通して起動する
#pacman -S base-devel mingw-w64-i686-toolchain mingw-w64-x86_64-toolchain autotools autogen
#pacman -S p7zip git nasm yasm python unzip
# cmake関連
#pacman -S mingw32/mingw-w64-i686-cmake mingw64/mingw-w64-x86_64-cmake
# 通常の pacman -S cmakeで導入しないこと
#普通にpacman -S mesonとやるとうまくdav1dがビルドできないので注意
#pacman -S mingw32/mingw-w64-i686-meson mingw64/mingw-w64-x86_64-meson
# harfbuzzに必要
#pacman -S gtk-doc mingw64/mingw-w64-x86_64-ragel mingw32/mingw-w64-i686-ragel
#fontconfigに必要
#pacman -S gperf mingw32/mingw-w64-i686-python-lxml mingw64/mingw-w64-x86_64-python-lxml
#pacman -S mingw-w64-i686-python mingw-w64-i686-python-six
#pacman -S mingw-w64-x86_64-python mingw-w64-x86_64-python-six
#libdoviに必要
# curl -o rustup-init.exe -sSL https://win.rustup.rs/
# ./rustup-init.exe -y --default-host=x86_64-pc-windows-gnu
# rustup install stable --profile minimal
# rustup default stable
# rustup target add x86_64-pc-windows-gnu
# rustup target add x86_64-pc-windows-msvc
# rustup target add i686-pc-windows-gnu
# rustup target add i686-pc-windows-msvc
# デフォルトをgnuのほうにしておかないとlinkエラーが出る
# rustup default stable-x86_64-pc-windows-gnu
# cargo install cargo-c
# CUDAフィルタ (exe, scale_cuda等): --enable-nonfree で nvcc を使う
# Vulkan
# pacman -S mingw-w64-i686-uasm mingw-w64-x86_64-uasm
if [ -n "${NUMBER_OF_PROCESSORS:-}" ]; then
    NJOBS=$NUMBER_OF_PROCESSORS
elif command -v nproc >/dev/null 2>&1; then
    # Linux/WSL2ではWindows由来のNUMBER_OF_PROCESSORSが設定されないことがある。
    NJOBS=$(nproc)
else
    NJOBS=1
fi
WORK_DIR=`pwd`
SCRIPT_PATH=$(readlink -f "${BASH_SOURCE[0]}")
SCRIPT_DIR=$(dirname -- "${SCRIPT_PATH}")
PATCHES_DIR=${WORK_DIR}/patches
YUVFILE=${WORK_DIR}/test.yuv
YUVFILE_10=${WORK_DIR}/test_10.yuv
TEST_YUV_8_URL="https://github.com/rigaya/ffmpeg_dlls_for_hwenc/releases/download/20250825/test_8.7z"
TEST_YUV_10_URL="https://github.com/rigaya/ffmpeg_dlls_for_hwenc/releases/download/20250825/test_10.7z"

BUILD_ALL="FALSE"
SSE4_2="FALSE"
UPDATE_FFMPEG="FALSE"
ENABLE_SWSCALE="FALSE"
FOR_FFMPEG4="FALSE"
FOR_AUDENC="FALSE"
FOR_TSREPLACE="FALSE"
FOR_PROBE="FALSE"
FOR_AMTK="FALSE"
ADD_TLVMMT="FALSE"
BUILD_EXE="FALSE"
ENABLE_GPL="FALSE"
ENABLE_NONFREE="FALSE"
DISABLE_CUDA="FALSE"
ENABLE_LTO="FALSE"
ENABLE_PGO="FALSE"
DISABLE_LIBVMAF="FALSE"
SKIP_SRC_ARCHIVE="FALSE"
SRC_ARCHIVE_ONLY="FALSE"
ENABLE_V4L2_MULTIPLANAR="FALSE"

set -e

# ビルド種別: audenc、exe、tsreplace、probe_nvenc、probe_vaapi、amtk
TARGET_BUILD=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-src-archive) SKIP_SRC_ARCHIVE="TRUE"; shift ;;
    --src-archive-only) SRC_ARCHIVE_ONLY="TRUE"; shift ;;
    --enable-gpl) ENABLE_GPL="TRUE"; shift ;;
    --enable-nonfree) ENABLE_NONFREE="TRUE"; shift ;;
    --disable-cuda) DISABLE_CUDA="TRUE"; shift ;;
    --enable-swscale) ENABLE_SWSCALE="TRUE"; shift ;;
    --disable-libvmaf) DISABLE_LIBVMAF="TRUE"; shift ;;
    --disable-pgo) ENABLE_PGO="FALSE"; shift ;;
    --lto) ENABLE_LTO="TRUE"; shift ;;
    --v4l2-multiplanar) ENABLE_V4L2_MULTIPLANAR="TRUE"; shift ;;
    -a|--all) BUILD_ALL="TRUE"; shift ;;
    -u|--update-ffmpeg) UPDATE_FFMPEG="TRUE"; shift ;;
    -r) FOR_FFMPEG4="TRUE"; shift ;;
    -amtk) FOR_AMTK="TRUE"; shift ;;
    -t|--target) TARGET_BUILD="$2"; shift 2 ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

if [ "$SRC_ARCHIVE_ONLY" = "TRUE" ] && [ "$SKIP_SRC_ARCHIVE" = "TRUE" ]; then
    echo "--src-archive-only and --skip-src-archive cannot be used together."
    exit 1
fi

if [ "$FOR_AMTK" = "TRUE" ]; then
    if [ -n "$TARGET_BUILD" ]; then
        echo "-amtk cannot be combined with --target."
        exit 1
    fi
    TARGET_DIR_NAME="amtk"
elif [ "$TARGET_BUILD" = "audenc" ]; then
    FOR_AUDENC="TRUE"
    BUILD_EXE="TRUE"
    TARGET_DIR_NAME="audenc"
elif [ "$TARGET_BUILD" = "exe" ]; then
    BUILD_EXE="TRUE"
    ENABLE_SWSCALE="TRUE"
    TARGET_DIR_NAME="exe"
elif [ "$TARGET_BUILD" = "tsreplace" ]; then
    FOR_TSREPLACE="TRUE"
    TARGET_DIR_NAME="tsreplace"
elif [ "$TARGET_BUILD" = "probe_nvenc" ] || [ "$TARGET_BUILD" = "probe_vaapi" ]; then
    FOR_PROBE="TRUE"
    TARGET_DIR_NAME="$TARGET_BUILD"
else
    TARGET_DIR_NAME="build_dll"
fi

SRC_DIR=${WORK_DIR}/src
TARGET_DIR=${WORK_DIR}/${TARGET_DIR_NAME}
BUILD_DIR=${TARGET_DIR}

echo TARGET_BUILD=$TARGET_BUILD
echo FOR_FFMPEG4=$FOR_FFMPEG4
echo SRC_DIR=$SRC_DIR
echo TARGET_DIR=$TARGET_DIR
echo ENABLE_V4L2_MULTIPLANAR=$ENABLE_V4L2_MULTIPLANAR
echo ENABLE_GPL=$ENABLE_GPL
echo ENABLE_NONFREE=$ENABLE_NONFREE
echo DISABLE_CUDA=$DISABLE_CUDA

mkdir -p $BUILD_DIR
mkdir -p $SRC_DIR
cd $SRC_DIR

if [ "$ENABLE_GPL" != "FALSE" ]; then
  if [ "$FOR_AMTK" = "TRUE" ]; then
    echo "--enable-gpl cannot be combined with -amtk (-amtk enables GPL by itself, without x264/x265/xvid)."
    exit 1
  fi
  if [ "$BUILD_EXE" = "FALSE" ] && [ "$SRC_ARCHIVE_ONLY" != "TRUE" ]; then
    echo "--enable-gpl can be only used when --target exe is set."
    exit 1
  fi
fi

if [ "$ENABLE_NONFREE" != "FALSE" ]; then
  if [ "$FOR_AMTK" = "TRUE" ]; then
    echo "--enable-nonfree cannot be combined with -amtk."
    exit 1
  fi
  if [ "$BUILD_EXE" = "FALSE" ] && [ "$SRC_ARCHIVE_ONLY" != "TRUE" ]; then
    echo "--enable-nonfree can be only used when --target exe is set."
    exit 1
  fi
fi

# [ "x86", "x64", "arm64" ]
if [ "${MSYSTEM:-}" = "MINGW32" ]; then
    TARGET_ARCH="x86"
    VC_ARCH="win32"
    FFMPEG_ARCH="i686"
    MINGWDIR="mingw32"
    CMAKE_GENERATOR="MSYS Makefiles"
    CARGOC_TARGET="i686-pc-windows-gnu"
elif [ "${MSYSTEM:-}" = "MINGW64" ]; then
    TARGET_ARCH="x64"
    VC_ARCH="x64"
    FFMPEG_ARCH="x86_64"
    MINGWDIR="mingw64"
    CMAKE_GENERATOR="MSYS Makefiles"
    CARGOC_TARGET="x86_64-pc-windows-gnu"
else
    case "$(uname -m)" in
        x86_64|amd64)
            TARGET_ARCH="x64"
            FFMPEG_ARCH="x86_64"
            CARGOC_TARGET="x86_64-unknown-linux-gnu"
            ;;
        i686|i386)
            TARGET_ARCH="x86"
            FFMPEG_ARCH="i686"
            CARGOC_TARGET="i686-unknown-linux-gnu"
            ;;
        aarch64|arm64)
            TARGET_ARCH="arm64"
            FFMPEG_ARCH="aarch64"
            CARGOC_TARGET="aarch64-unknown-linux-gnu"
            ;;
        *)
            echo "Unsupported host architecture: $(uname -m)"
            exit 1
            ;;
    esac
    VC_ARCH=
    MINGWDIR=
    CMAKE_GENERATOR="Unix Makefiles"
fi

if [ "$MINGWDIR" = "" ]; then
    FFMPEG_TARGET_OS="linux"
else
    FFMPEG_TARGET_OS="mingw32"
fi

if [ "$FOR_PROBE" = "TRUE" ]; then
    if [ "$MINGWDIR" != "" ] || [ "$FOR_FFMPEG4" = "TRUE" ]; then
        echo "probe_nvencとprobe_vaapiは現行FFmpegのLinuxビルド専用です。" >&2
        exit 1
    fi
    if [ "$SRC_ARCHIVE_ONLY" = "TRUE" ]; then
        echo "probe_nvencとprobe_vaapiでは--src-archive-onlyを指定できません。" >&2
        exit 1
    fi
fi

if [ "$FOR_AMTK" = "TRUE" ]; then
    if [ "${MSYSTEM:-}" != "MINGW64" ] || [ "$TARGET_ARCH" != "x64" ]; then
        echo "-amtk is only supported for MINGW64 x64."
        exit 1
    fi
    if [ "$FOR_FFMPEG4" = "TRUE" ] || [ "$ENABLE_V4L2_MULTIPLANAR" = "TRUE" ]; then
        echo "-amtk cannot be combined with -r or --v4l2-multiplanar."
        exit 1
    fi
fi

if [ "$ENABLE_V4L2_MULTIPLANAR" = "TRUE" ]; then
    if [ "$FOR_FFMPEG4" = "TRUE" ] || [ "$MINGWDIR" != "" ] || [ "$TARGET_ARCH" != "arm64" ] || [ "$BUILD_EXE" = "TRUE" ]; then
        echo "--v4l2-multiplanar is only supported for Linux arm64 FFmpeg 8 static library builds."
        exit 1
    fi
fi

PYTHON_BIN="python"
if ! command -v "${PYTHON_BIN}" >/dev/null 2>&1; then
    PYTHON_BIN="python3"
fi
if ! command -v "${PYTHON_BIN}" >/dev/null 2>&1; then
    echo "python/python3 not found."
    exit 1
fi

INSTALL_DIR=$BUILD_DIR/$TARGET_ARCH/build
RELEASE_DIR=$BUILD_DIR/$TARGET_ARCH/build_release
PKG_CONFIG_PATH_FFMPEG=${INSTALL_DIR}/lib/pkgconfig
FFMPEG_WORK_DIR=$BUILD_DIR/$TARGET_ARCH/ffmpeg
FFMPEG_TMP_DIR=${FFMPEG_WORK_DIR}/tmp/$TARGET_ARCH


LIBSTDCXX_A=
LIBSTDCXX_DIR=
# -lstdc++ だと MinGW で libstdc++-6.dll が選ばれる。
# 絶対パスの .a は FFmpeg configure が -l より前に並べ替えリンクに失敗する。
# -l:libstdc++.a なら静的 .a を明示でき、かつ -l 形式のためリンク順も崩れない。
LIBSTDCXX_A=`gcc -print-file-name=libstdc++.a 2>/dev/null || true`
if [ -n "$LIBSTDCXX_A" ] && [ -f "$LIBSTDCXX_A" ]; then
    LIBSTDCXX_DIR=`dirname "$LIBSTDCXX_A"`
fi
LIBSTDCXX_STATIC_FLAGS="-Wl,-Bstatic -lstdc++ -Wl,-Bdynamic"
if [ -n "$LIBSTDCXX_A" ] && [ -f "$LIBSTDCXX_A" ]; then
    LIBSTDCXX_STATIC_FLAGS="-l:libstdc++.a"
fi

TUNE_FLAG=""
if [ "$TARGET_ARCH" = "x86" ] || [ "$TARGET_ARCH" = "x64" ]; then
    for target_arch in alderlake skylake; do
        if echo 'int main(){return 0;}' | \
            "${CC:-gcc}" -x c - -c -mtune=${target_arch} -o /dev/null >/dev/null 2>&1; then
            TUNE_FLAG="-mtune=${target_arch}"
            break
        fi
    done
fi

if [ -n "$TUNE_FLAG" ]; then
    echo "Using $TUNE_FLAG"
else
    echo "No supported -mtune found, building without -mtune"
fi

FFMPEG_DISABLE_ASM=""
#BUILD_CCFLAGS="${TUNE_FLAG} -msse2 -fexcess-precision=fast -mfpmath=sse -ffast-math -fomit-frame-pointer -ffunction-sections -fno-ident -D_FORTIFY_SOURCE=0 -I${INSTALL_DIR}/include"
BUILD_ARCH_CCFLAGS=""
FFMPEG_ARCH_CFLAGS=""
if [ "$TARGET_ARCH" = "x86" ] || [ "$TARGET_ARCH" = "x64" ]; then
    BUILD_ARCH_CCFLAGS="${TUNE_FLAG} -msse2 -mfpmath=sse"
    FFMPEG_ARCH_CFLAGS="-msse2"
fi
BUILD_CCFLAGS="${BUILD_ARCH_CCFLAGS} -fomit-frame-pointer -fno-ident -D_FORTIFY_SOURCE=0 -I${INSTALL_DIR}/include"
BUILD_LDFLAGS="-Wl,--strip-all -L${INSTALL_DIR}/lib"
if [ $TARGET_ARCH = "x86" ]; then
    BUILD_CCFLAGS="${BUILD_CCFLAGS} -m32 -mstackrealign"
    #  libavcodec/h264_cabac.c: In function 'ff_h264_decode_mb_cabac': libavcodec/x86/cabac.h:192:5: error: 'asm' operand has impossible 対策
    FFMPEG_DISABLE_ASM="--disable-inline-asm"
fi
if [ "$MINGWDIR" != "" ]; then
    BUILD_LDFLAGS="${BUILD_LDFLAGS} -static -static-libgcc -static-libstdc++"
else
    BUILD_LDFLAGS="${BUILD_LDFLAGS} ${LIBSTDCXX_STATIC_FLAGS}"
fi

if [ $ENABLE_LTO = "TRUE" ]; then
    BUILD_CCFLAGS="-flto -ffat-lto-objects ${BUILD_CCFLAGS}"
    BUILD_LDFLAGS="-flto=auto ${BUILD_LDFLAGS}"
else
    BUILD_CCFLAGS="-ffunction-sections ${BUILD_CCFLAGS}"
    BUILD_LDFLAGS="-Wl,--gc-sections ${BUILD_LDFLAGS}"
fi

PROFILE_GEN_CC="-fprofile-generate -fprofile-partial-training"
PROFILE_GEN_LD="-fprofile-generate -fprofile-partial-training"
PROFILE_USE_CC="-fprofile-use"
PROFILE_USE_LD="-fprofile-use"
PROFILE_SVTAV1="-fprofile-correction"

if [ "$FOR_FFMPEG4" = "TRUE" ]; then
    FFMPEG_DIR_NAME="ffmpeg4_dll"
else
    FFMPEG_DIR_NAME="ffmpeg_dll"
fi
if [ $SSE4_2 = "TRUE" ] && [ "$TARGET_ARCH" = "x86" -o "$TARGET_ARCH" = "x64" ]; then
    FFMPEG_DIR_NAME="${FFMPEG_DIR_NAME}_sse42"
    FFMPEG_ARCH_CFLAGS="-msse4.2 -mpopcnt"
fi

# static link用のフラグ (これらがないとundefined referenceが出る)
BUILD_CCFLAGS="${BUILD_CCFLAGS} -DLIBXML_STATIC -DFRIBIDI_LIB_STATIC"

# lameのstaticビルドに必要
BUILD_CCFLAGS="${BUILD_CCFLAGS} -DNCURSES_STATIC"

# small build用のフラグと通常用のフラグ
BUILD_CCFLAGS_SMALL="-Os -fno-unroll-loops ${BUILD_CCFLAGS}"
BUILD_CCFLAGS="-O3 ${BUILD_CCFLAGS}"

if [ $ENABLE_SWSCALE = "TRUE" ]; then
    FFMPEG_DIR_NAME="${FFMPEG_DIR_NAME}_swscale"
fi
if [ $ADD_TLVMMT = "TRUE" ]; then
    FFMPEG_DIR_NAME="${FFMPEG_DIR_NAME}_tlvmmt"
fi
if [ $FOR_AUDENC = "TRUE" ]; then
    FFMPEG_DIR_NAME="${FFMPEG_DIR_NAME}_audenc"
fi
if [ $FOR_TSREPLACE = "TRUE" ]; then
    FFMPEG_DIR_NAME="${FFMPEG_DIR_NAME}_tsreplace"
fi
if [ $FOR_AMTK = "TRUE" ]; then
    FFMPEG_DIR_NAME="${FFMPEG_DIR_NAME}_amtk"
fi
if [ $BUILD_EXE = "TRUE" ]; then
    FFMPEG_DIR_NAME="${FFMPEG_DIR_NAME}_exe"
fi
if [ $BUILD_ALL != "FALSE" ]; then
    UPDATE_FFMPEG="TRUE"
fi

echo TARGET_ARCH=$TARGET_ARCH
echo BUILD_ALL=$BUILD_ALL
echo SSE4_2=$SSE4_2
echo UPDATE_FFMPEG=$UPDATE_FFMPEG
echo FOR_AUDENC=$FOR_AUDENC
echo FOR_TSREPLACE=$FOR_TSREPLACE
echo FOR_AMTK=$FOR_AMTK
echo ENABLE_SWSCALE=$ENABLE_SWSCALE
echo FFMPEG_DIR_NAME=$FFMPEG_DIR_NAME
echo BUILD_EXE=$BUILD_EXE
echo ENABLE_LTO=$ENABLE_LTO
echo INSTALL_DIR=$INSTALL_DIR
echo RELEASE_DIR=$RELEASE_DIR
echo FFMPEG_WORK_DIR=$FFMPEG_WORK_DIR

# ============================================================
# ライブラリごとのビルドフラグ設定
# ビルド設定に基づいて、必要なライブラリのみビルドする
# ============================================================

# ライブラリのビルドが必要か判定するヘルパー関数
should_build() {
    local flag_name="BUILD_LIB_$1"
    [ "${!flag_name}" = "TRUE" ]
}

# FFmpeg CUDAフィルタ (scale_cuda 等) は cuda-nvcc のみ。
# cuda-llvm は MinGW では使わない。cuda-nvcc は --enable-nonfree が必要。
# nvcc 用 CUDA Toolkit 探索 (build_libvmaf.sh と同じ候補)
find_ffmpeg_cuda_path() {
    if [ -n "${CUDA_PATH:-}" ]; then
        if [ "$MINGWDIR" != "" ]; then
            case "${CUDA_PATH}" in
                *:*) CUDA_PATH="$(cygpath -u "${CUDA_PATH}")" ;;
            esac
        fi
        [ -d "${CUDA_PATH}" ] && return 0
    fi
    if [ "$MINGWDIR" != "" ]; then
        local candidate
        for candidate in \
            /c/ProgramAnother/CUDA/v12.9 \
            /c/ProgramAnother/CUDA/v12.8 \
            /c/ProgramAnother/CUDA/v12.4 \
            /c/ProgramAnother/CUDA/v11.8 \
            "/c/Program Files/NVIDIA GPU Computing Toolkit/CUDA/v12.9" \
            "/c/Program Files/NVIDIA GPU Computing Toolkit/CUDA/v12.8" \
            "/c/Program Files/NVIDIA GPU Computing Toolkit/CUDA/v12.4" \
            "/c/Program Files/NVIDIA GPU Computing Toolkit/CUDA/v11.8"
        do
            if [ -d "$candidate" ]; then
                CUDA_PATH="$candidate"
                return 0
            fi
        done
    else
        local candidate
        for candidate in /usr/local/cuda /opt/cuda; do
            if [ -d "$candidate" ]; then
                CUDA_PATH="$candidate"
                return 0
            fi
        done
        if command -v nvcc >/dev/null 2>&1; then
            CUDA_PATH="$(cd "$(dirname "$(dirname "$(command -v nvcc)")")" && pwd)"
            return 0
        fi
    fi
    return 1
}

find_ffmpeg_cuda_nvcc() {
    FFMPEG_CUDA_NVCC=""
    local candidate
    for candidate in \
        "$(command -v nvcc 2>/dev/null || true)" \
        "$(command -v nvcc.exe 2>/dev/null || true)" \
        "${CUDA_PATH:+$CUDA_PATH/bin/nvcc}" \
        "${CUDA_PATH:+$CUDA_PATH/bin/nvcc.exe}"
    do
        [ -n "$candidate" ] || continue
        if [ -x "$candidate" ]; then
            FFMPEG_CUDA_NVCC="$candidate"
            return 0
        fi
        if [ -x "${candidate}.exe" ]; then
            FFMPEG_CUDA_NVCC="${candidate}.exe"
            return 0
        fi
    done
    return 1
}

# Normalize .pc files to force static libstdc++ linkage in a way that works
# with FFmpeg configure checks driven by `cc`.
normalize_static_libstdcxx_pc_dir() {
    local pc_dir="$1"
    [ -d "$pc_dir" ] || return 0
    # -lstdc++ は MinGW で DLL が選ばれることがある。
    # 絶対パスの .a は FFmpeg configure がリンク順を崩す。
    # どちらも避け、静的 libstdc++.a を -l: で明示する。
    local replacement="$LIBSTDCXX_STATIC_FLAGS"
    local replacement_escaped=
    replacement_escaped=$(printf '%s' "$replacement" | sed -e 's/[\/&]/\\&/g')
    shopt -s nullglob
    local pc=
    for pc in "$pc_dir"/*.pc; do
        sed -E -i \
            -e "s|-Wl,-Bstatic[[:space:]]+-lstdc\\+\\+[[:space:]]+-Wl,-Bdynamic|${replacement_escaped}|g" \
            -e "s|-L[^[:space:]]+[[:space:]]+-l:libstdc\\+\\+\\.a|${replacement_escaped}|g" \
            -e "s|-l[A-Z]:/[^[:space:]]*/libstdc\\+\\+\\.a|${replacement_escaped}|g" \
            -e "s|[A-Z]:/[^[:space:]]*/libstdc\\+\\+\\.a|${replacement_escaped}|g" \
            -e "s|/usr/lib/gcc/[^[:space:]]+/[0-9.]+/libstdc\\+\\+\\.a|${replacement_escaped}|g" \
            -e "s|-static-libstdc\\+\\+|${replacement_escaped}|g" \
            -e "s#(^|[[:space:]])-lstdc\\+\\+([[:space:]]|$)#\\1${replacement_escaped}\\2#g" \
            -e 's/-Wl,-Bstatic[[:space:]]+-Wl,-Bstatic/-Wl,-Bstatic/g' \
            -e 's/-Wl,-Bdynamic[[:space:]]+-Wl,-Bdynamic/-Wl,-Bdynamic/g' \
            "$pc"
    done
    shopt -u nullglob
}

# Linux の静的 FFmpeg を利用する側で共有 liblzma が選ばれないよう、
# pkg-config の指定を liblzma.a の完全一致検索へ正規化する。
normalize_static_liblzma_pc_dir() {
    local pc_dir="$1"
    [ -d "$pc_dir" ] || return 0
    shopt -s nullglob
    local pc=
    for pc in "$pc_dir"/*.pc; do
        sed -E -i \
            -e 's/(^|[[:space:]])-llzma([[:space:]]|$)/\1-l:liblzma.a\2/g' \
            "$pc"
    done
    shopt -u nullglob
}

# MinGW shared DLL リンク時、iconv/winpthread を DLL ではなく静的 .a へ強制する。
# -liconv / -lpthread は同名の .dll.a が優先され libiconv-2.dll / libwinpthread-1.dll 依存になる。
force_mingw_static_iconv_pthread_flags() {
    local file="$1"
    [ -f "$file" ] || return 0
    sed -E -i \
        -e 's/-liconv\b/-l:libiconv.a/g' \
        -e 's/-lpthread\b/-l:libwinpthread.a/g' \
        -e 's/-lwinpthread\b/-l:libwinpthread.a/g' \
        "$file"
}

normalize_mingw_static_iconv_pthread_pc_dir() {
    local pc_dir="$1"
    [ -d "$pc_dir" ] || return 0
    shopt -s nullglob
    local pc=
    for pc in "$pc_dir"/*.pc; do
        force_mingw_static_iconv_pthread_flags "$pc"
    done
    shopt -u nullglob
}

# FFmpeg configure 後の EXTRALIBS から動的 iconv/pthread 参照を除去する。
# -pthread はコンパイルフラグでも使われるため EXTRALIBS 行のみ置換する。
# あわせて libstdc++/libatomic/nanosleep 由来の winpthread 参照を静的リンクで解消する。
force_mingw_static_iconv_pthread_in_ffmpeg_config() {
    local ffmpeg_dir="$1"
    local config_mak="${ffmpeg_dir}/ffbuild/config.mak"
    local config_sh="${ffmpeg_dir}/ffbuild/config.sh"
    if [ -f "$config_mak" ]; then
        force_mingw_static_iconv_pthread_flags "$config_mak"
        sed -E -i \
            -e '/^EXTRALIBS/s/(^|[[:space:]])-pthread\b/\1-l:libwinpthread.a/g' \
            "$config_mak"
        # w32threads でも time.o の nanosleep/clock_gettime や libstdc++ が winpthread を要求する
        sed -E -i \
            -e '/^EXTRALIBS(-[^=]+)?=/{ /-l:libwinpthread\.a/! s/$/ -l:libwinpthread.a/; }' \
            "$config_mak"
    fi
    if [ -f "$config_sh" ]; then
        force_mingw_static_iconv_pthread_flags "$config_sh"
        sed -E -i \
            -e '/^extralibs_/s/(^|[[:space:]])-pthread\b/\1-l:libwinpthread.a/g' \
            "$config_sh"
        sed -E -i \
            -e '/^extralibs_/{ /-l:libwinpthread\.a/! s/"$/ -l:libwinpthread.a"/; }' \
            "$config_sh"
    fi
}

# FFmpeg 4.0 は zlib/bzlib/lzma を -lz/-lbz2/-llzma で探す。
# 自前で入れた静的アーカイブを、MinGW の同名 .dll.a より優先する。
force_mingw_static_z_bz2_lzma_in_ffmpeg_config() {
    local ffmpeg_dir="$1"
    local file
    for file in "${ffmpeg_dir}/ffbuild/config.mak" "${ffmpeg_dir}/ffbuild/config.sh"; do
        [ -f "$file" ] || continue
        sed -E -i \
            -e 's/-lz\b/-l:libz.a/g' \
            -e 's/-lbz2\b/-l:libbz2.a/g' \
            -e 's/-llzma\b/-l:liblzma.a/g' \
            -e 's/-lmfx\b/-l:libmfx.a/g' \
            "$file"
    done
}

# GCC 14 以降は暗黙宣言やポインタ型の不一致をエラーにする。
# FFmpeg 4.0.2 向けに、configure が付けた -Werror=* より後で無効化する。
relax_ffmpeg40_gcc_errors() {
    local config_mak="$1/ffbuild/config.mak"
    [ -f "$config_mak" ] || return 0
    sed -E -i \
        -e '/^CFLAGS=/s/$/ -Wno-error=implicit-function-declaration -Wno-error=implicit-int -Wno-error=int-conversion -Wno-error=incompatible-pointer-types -Wno-error=deprecated-declarations/' \
        "$config_mak"
}

start_build() {
    echo "=== Building $1 ======================================="
}

CURL_RETRY_ALL_ERRORS=
case "$(curl --help all 2>/dev/null || true)" in
    *--retry-all-errors*)
        CURL_RETRY_ALL_ERRORS="--retry-all-errors"
        ;;
esac

download_archive() {
    local output="$1"
    shift

    if [ $# -eq 0 ]; then
        echo "download_archive: no URL specified for ${output}."
        return 1
    fi

    if [ -f "${output}" ] && [ -s "${output}" ]; then
        echo "Already have ${output}, skipping download."
        return 0
    fi

    local tmp="${output}.part"
    local url=
    local curl_status=0

    rm -f "${tmp}"
    for url in "$@"; do
        echo "Downloading ${output} from ${url}"
        rm -f "${tmp}"
        # ffmpeg.org などは遅い/途切れやすいので、低速切断でリトライを促す
        if curl -fL \
            --retry 5 \
            --retry-delay 5 \
            ${CURL_RETRY_ALL_ERRORS} \
            --connect-timeout 30 \
            --speed-limit 1000 \
            --speed-time 60 \
            -o "${tmp}" \
            "${url}"; then
            mv "${tmp}" "${output}"
            return 0
        else
            curl_status=$?
            echo "curl failed for ${url} (exit=${curl_status})"
        fi
    done

    echo "Failed to download ${output}."
    rm -f "${tmp}"
    return 1
}

verify_sha256() {
    local file="$1"
    local expected="$2"
    local actual=

    actual=$(sha256sum "${file}" | cut -d' ' -f1)
    if [ "${actual,,}" != "${expected,,}" ]; then
        echo "SHA256 mismatch for ${file}: expected ${expected}, got ${actual}."
        return 1
    fi
}

ensure_test_yuv_files() {
    local work_dir
    work_dir="$(dirname "${YUVFILE}")"

    if [ ! -f "${YUVFILE}" ]; then
        if ! command -v 7z >/dev/null 2>&1; then
            echo "7z is required to extract test_8.7z."
            exit 1
        fi
        download_archive "${work_dir}/test_8.7z" "${TEST_YUV_8_URL}"
        7z x -y "${work_dir}/test_8.7z" -o"${work_dir}"
    fi
    if [ ! -f "${YUVFILE}" ]; then
        echo "test.yuv not found after extracting test_8.7z."
        exit 1
    fi

    if [ ! -f "${YUVFILE_10}" ]; then
        if ! command -v 7z >/dev/null 2>&1; then
            echo "7z is required to extract test_10.7z."
            exit 1
        fi
        download_archive "${work_dir}/test_10.7z" "${TEST_YUV_10_URL}"
        7z x -y "${work_dir}/test_10.7z" -o"${work_dir}"
    fi
    if [ ! -f "${YUVFILE_10}" ]; then
        echo "test_10.yuv not found after extracting test_10.7z."
        exit 1
    fi
}

# --- 全ライブラリのビルドフラグを初期化 (FALSE = ビルドしない) ---
BUILD_LIB_ZLIB="FALSE"
BUILD_LIB_BZIP2="FALSE"
BUILD_LIB_LZMA="FALSE"
BUILD_LIB_LIBPNG="FALSE"
BUILD_LIB_EXPAT="FALSE"
BUILD_LIB_FREETYPE="FALSE"
BUILD_LIB_LIBICONV="FALSE"
BUILD_LIB_FONTCONFIG="FALSE"
BUILD_LIB_FRIBIDI="FALSE"
BUILD_LIB_HARFBUZZ="FALSE"
BUILD_LIB_LIBUNIBREAK="FALSE"
BUILD_LIB_LIBASS="FALSE"
BUILD_LIB_LIBASS_DLL="FALSE"
BUILD_LIB_OPUS="FALSE"
BUILD_LIB_LIBOGG="FALSE"
BUILD_LIB_LIBVORBIS="FALSE"
BUILD_LIB_SPEEX="FALSE"
BUILD_LIB_LAME="FALSE"
BUILD_LIB_LIBSNDFILE="FALSE"
BUILD_LIB_TWOLAME="FALSE"
BUILD_LIB_SOXR="FALSE"
BUILD_LIB_LIBXML2="FALSE"
BUILD_LIB_LIBBLURAY="FALSE"
BUILD_LIB_ARIBB24="FALSE"
BUILD_LIB_LIBARIBCAPTION="FALSE"
BUILD_LIB_DAV1D="FALSE"
BUILD_LIB_LIBVPL="FALSE"
BUILD_LIB_LIBMFX="FALSE"
BUILD_LIB_LIBVPX="FALSE"
BUILD_LIB_NV_CODEC_HEADERS="FALSE"
BUILD_LIB_LIBXXHASH="FALSE"
BUILD_LIB_DOVI_TOOL="FALSE"
BUILD_LIB_GLSLANG="FALSE"
BUILD_LIB_LIBJPEG_TURBO="FALSE"
BUILD_LIB_LCMS2="FALSE"
BUILD_LIB_SHADERC="FALSE"
BUILD_LIB_SPIRV_CROSS="FALSE"
BUILD_LIB_VULKAN_LOADER="FALSE"
BUILD_LIB_LIBPLACEBO="FALSE"
BUILD_LIB_LIBPLACEBO_DLL="FALSE"
BUILD_LIB_ZIMG="FALSE"
BUILD_LIB_VVENC="FALSE"
BUILD_LIB_SVT_AV1="FALSE"
BUILD_LIB_XVIDCORE="FALSE"
BUILD_LIB_X264="FALSE"
BUILD_LIB_X265="FALSE"
BUILD_LIB_LIBVMAF="FALSE"

# --- amtk (nekopanda/FFmpeg amatsukaze, FFmpeg 4.0.2) 向け ---
# build_dep.sh の ffmpeg_nekopanda と同じく、zlib / bzip2 / lzma / iconv / nv-codec-headers。
# QSV デコードは FFmpeg 4.0.2 の --enable-libmfx。libvpl はこの版には無い。
# bzip2 / lzma / libmfx dispatcher は自前の静的ライブラリを使う。iconv は MinGW 同梱の libiconv.a。
# xlib / vaapi は MinGW では使わない。
if [ "$FOR_AMTK" = "TRUE" ]; then
    BUILD_LIB_ZLIB="TRUE"
    BUILD_LIB_BZIP2="TRUE"
    BUILD_LIB_LZMA="TRUE"
    BUILD_LIB_LIBMFX="TRUE"
    if [ "$DISABLE_CUDA" != "TRUE" ]; then
        BUILD_LIB_NV_CODEC_HEADERS="TRUE"
    fi
fi

# --- tsreplace向け最小構成 ---
if [ "$FOR_TSREPLACE" = "TRUE" ]; then
    BUILD_LIB_ZLIB="TRUE"
    BUILD_LIB_BZIP2="TRUE"
    BUILD_LIB_LZMA="TRUE"
    BUILD_LIB_LIBPNG="TRUE"
fi

# --- 音声系ライブラリ (通常モードで必要) ---
if [ "$FOR_TSREPLACE" != "TRUE" ] && [ "$FOR_AMTK" != "TRUE" ] && [ "$FOR_PROBE" != "TRUE" ]; then
    BUILD_LIB_OPUS="TRUE"
    BUILD_LIB_LIBOGG="TRUE"
    BUILD_LIB_LIBVORBIS="TRUE"
    BUILD_LIB_SPEEX="TRUE"
    BUILD_LIB_LAME="TRUE"
    BUILD_LIB_LIBSNDFILE="TRUE"
    BUILD_LIB_TWOLAME="TRUE"
    BUILD_LIB_SOXR="TRUE"
fi

# --- 映像系ライブラリ (audenc以外で必要) ---
if [ "$FOR_AUDENC" != "TRUE" ] && [ "$FOR_TSREPLACE" != "TRUE" ] && [ "$FOR_AMTK" != "TRUE" ] && [ "$FOR_PROBE" != "TRUE" ]; then
    # 基本ライブラリ (字幕・フォント描画の依存チェーン)
    # freetype <- zlib, bzip2, libpng
    # fontconfig <- freetype, libiconv, expat, libpng
    BUILD_LIB_ZLIB="TRUE"
    BUILD_LIB_BZIP2="TRUE"
    BUILD_LIB_LZMA="TRUE"
    BUILD_LIB_LIBPNG="TRUE"
    BUILD_LIB_EXPAT="TRUE"
    BUILD_LIB_FREETYPE="TRUE"
    #BUILD_LIB_LIBICONV="TRUE"
    BUILD_LIB_FONTCONFIG="TRUE"

    # 字幕関連
    # libass <- freetype, fribidi, fontconfig, (harfbuzz, libunibreak: x64のみ)
    BUILD_LIB_FRIBIDI="TRUE"
    BUILD_LIB_LIBASS="TRUE"

    # デコーダー/デマクサー関連
    BUILD_LIB_LIBXML2="TRUE"
    BUILD_LIB_ARIBB24="TRUE"
    BUILD_LIB_LIBARIBCAPTION="TRUE"
    BUILD_LIB_DAV1D="TRUE"

    # HWアクセラレーション関連
    if [ "$TARGET_ARCH" != "arm64" ]; then
        BUILD_LIB_LIBVPL="TRUE"
        BUILD_LIB_NV_CODEC_HEADERS="TRUE"
    fi

    # 映像コーデック
    BUILD_LIB_LIBVPX="TRUE"

    # GPU/Vulkan関連 (libplacebo依存チェーン)
    # libplacebo <- libjpeg, lcms2, shaderc, SPIRV-Cross, dovi_tool, libxxhash, Vulkan-Loader
    if [ "$TARGET_ARCH" != "arm64" ]; then
        BUILD_LIB_LIBXXHASH="TRUE"
        BUILD_LIB_DOVI_TOOL="TRUE"
        BUILD_LIB_LIBJPEG_TURBO="TRUE"
        BUILD_LIB_LCMS2="TRUE"
        BUILD_LIB_SHADERC="TRUE"
        BUILD_LIB_SPIRV_CROSS="TRUE"
        BUILD_LIB_VULKAN_LOADER="TRUE"
        BUILD_LIB_LIBPLACEBO="TRUE"
    fi

    # 画像処理
    BUILD_LIB_ZIMG="TRUE"

    #bluray
    BUILD_LIB_LIBBLURAY="TRUE"

    # x86ではビルドしないライブラリ
    if [ "$TARGET_ARCH" != "x86" ]; then
        BUILD_LIB_HARFBUZZ="TRUE"
        BUILD_LIB_LIBUNIBREAK="TRUE"
        # エンコーダー (x86以外)
        BUILD_LIB_VVENC="TRUE"
        BUILD_LIB_SVT_AV1="TRUE"
    fi

    # exe/dll固有のライブラリ
    if [ "$BUILD_EXE" = "TRUE" ]; then
        # exe: libplaceboを使う場合のみglslangが必要, DLL版ライブラリは不要
        if [ "${BUILD_LIB_LIBPLACEBO}" = "TRUE" ]; then
            BUILD_LIB_GLSLANG="TRUE"
        fi
    else
        # dll: DLL版ライブラリが必要, libblurayも使用
        if [ "$MINGWDIR" != "" ] && [ "${BUILD_LIB_LIBPLACEBO}" = "TRUE" ]; then
            BUILD_LIB_LIBASS_DLL="TRUE"
            BUILD_LIB_LIBPLACEBO_DLL="TRUE"
        elif [ "$MINGWDIR" != "" ]; then
            BUILD_LIB_LIBASS_DLL="TRUE"
        fi
    fi

    # GPLライブラリ (--enable-gpl指定時のみ)
    if [ "$ENABLE_GPL" = "TRUE" ]; then
        BUILD_LIB_XVIDCORE="TRUE"
        BUILD_LIB_X264="TRUE"
        BUILD_LIB_X265="TRUE"
    fi

    # exe向けlibvmaf。x64では既定でCUDA対応、それ以外または--disable-cudaではCPU版。
    if [ "$BUILD_EXE" = "TRUE" ] && [ "$FOR_AUDENC" != "TRUE" ] && [ "$DISABLE_LIBVMAF" != "TRUE" ]; then
        BUILD_LIB_LIBVMAF="TRUE"
    fi
fi

# Linux静的リンク用途では、DLL専用ターゲットのみ無効化する
if [ "$MINGWDIR" = "" ]; then
    # static libplacebo連鎖は有効のまま維持する
    BUILD_LIB_LIBPLACEBO_DLL="FALSE"
    BUILD_LIB_LIBBLURAY="FALSE"
    #BUILD_LIB_LIBARIBCAPTION="FALSE"
    #BUILD_LIB_SOXR="FALSE"
    #BUILD_LIB_TWOLAME="FALSE"
    #BUILD_LIB_VVENC="FALSE"
    #BUILD_LIB_SVT_AV1="FALSE"
fi

# --- ビルドフラグの表示 ---
echo "--- Library build flags (TRUE only) ---"
for flag in BUILD_LIB_ZLIB BUILD_LIB_BZIP2 BUILD_LIB_LZMA BUILD_LIB_LIBPNG BUILD_LIB_EXPAT BUILD_LIB_FREETYPE BUILD_LIB_LIBICONV BUILD_LIB_FONTCONFIG BUILD_LIB_FRIBIDI BUILD_LIB_HARFBUZZ BUILD_LIB_LIBUNIBREAK BUILD_LIB_LIBASS BUILD_LIB_LIBASS_DLL BUILD_LIB_OPUS BUILD_LIB_LIBOGG BUILD_LIB_LIBVORBIS BUILD_LIB_SPEEX BUILD_LIB_LAME BUILD_LIB_LIBSNDFILE BUILD_LIB_TWOLAME BUILD_LIB_SOXR BUILD_LIB_LIBXML2 BUILD_LIB_LIBBLURAY BUILD_LIB_ARIBB24 BUILD_LIB_LIBARIBCAPTION BUILD_LIB_DAV1D BUILD_LIB_LIBVPL BUILD_LIB_LIBMFX BUILD_LIB_LIBVPX BUILD_LIB_NV_CODEC_HEADERS BUILD_LIB_LIBXXHASH BUILD_LIB_DOVI_TOOL BUILD_LIB_GLSLANG BUILD_LIB_LIBJPEG_TURBO BUILD_LIB_LCMS2 BUILD_LIB_SHADERC BUILD_LIB_SPIRV_CROSS BUILD_LIB_VULKAN_LOADER BUILD_LIB_LIBPLACEBO BUILD_LIB_LIBPLACEBO_DLL BUILD_LIB_ZIMG BUILD_LIB_VVENC BUILD_LIB_SVT_AV1 BUILD_LIB_XVIDCORE BUILD_LIB_X264 BUILD_LIB_X265 BUILD_LIB_LIBVMAF; do
    if [ "${!flag}" = "TRUE" ]; then
        echo "  $flag"
    fi
done

#--- src圧縮 (ビルド末尾 / --src-archive-only 共通) -----------
create_src_archive() {
    cd "$SRC_DIR"
    SRC_7Z_FILENAME=ffmpeg_lgpl_src.7z
    SRC_GPL_LIBS=
    SRC_EXE_LIBS=
    SRC_ENCODER_LIBS=
    SRC_VMAF_LIBS=
    if [ "${ENABLE_GPL}" != "FALSE" ]; then
        SRC_7Z_FILENAME=ffmpeg_gpl_src.7z
        SRC_GPL_LIBS="$SRC_DIR/x264* $SRC_DIR/x265* $SRC_DIR/xvidcore*"
    fi
    if [ "$TARGET_ARCH" != "x86" ]; then
        SRC_ENCODER_LIBS="$SRC_DIR/svt-av1* $SRC_DIR/vvenc*"
    fi
    if [ "${BUILD_LIB_LIBVMAF}" = "TRUE" ]; then
        SRC_VMAF_LIBS="$SRC_DIR/vmaf*"
    fi

    rm -f "${SRC_7Z_FILENAME}"
    echo "compressing src file -> ${SRC_DIR}/${SRC_7Z_FILENAME} ..."

    collect_existing_paths() {
        local out_var="$1"
        shift
        local files=()
        local pattern
        local matched
        for pattern in "$@"; do
            matched=()
            for f in $pattern; do
                if [ -e "$f" ]; then
                    matched+=("$f")
                fi
            done
            if [ ${#matched[@]} -gt 0 ]; then
                files+=("${matched[@]}")
            fi
        done
        eval "$out_var=(\"\${files[@]}\")"
    }

    collect_existing_paths SRC_ARCHIVE_PATHS \
        "$SRC_DIR/ffmpeg*" "$SRC_DIR/opus*" "$SRC_DIR/libogg*" "$SRC_DIR/libvorbis*" \
        "$SRC_DIR/lame*" "$SRC_DIR/libsndfile*" "$SRC_DIR/twolame*" "$SRC_DIR/soxr*" "$SRC_DIR/speex*" \
        "$SRC_DIR/expat*" "$SRC_DIR/freetype*" "$SRC_DIR/harfbuzz*" "$SRC_DIR/libunibreak*" \
        "$SRC_DIR/libiconv*" "$SRC_DIR/fontconfig*" \
        "$SRC_DIR/libpng*" "$SRC_DIR/libass*" "$SRC_DIR/bzip2*" "$SRC_DIR/libbluray*" \
        "$SRC_DIR/glslang*" "$SRC_DIR/zimg*" \
        "$SRC_DIR/aribb24*" "$SRC_DIR/libaribcaption*" "$SRC_DIR/libxml2*" "$SRC_DIR/dav1d*" \
        "$SRC_DIR/libvpl*" "$SRC_DIR/mfx_dispatch*" "$SRC_DIR/libvpx*" "$SRC_DIR/nv-codec-headers*" \
        "$SRC_DIR/libxxhash*" "$SRC_DIR/shaderc*" "$SRC_DIR/SPIRV-Cross*" \
        "$SRC_DIR/dovi_tool*" "$SRC_DIR/libjpeg-*" "$SRC_DIR/lcms2*" "$SRC_DIR/libplacebo*" "$SRC_DIR/Vulkan-Loader*" \
        $SRC_GPL_LIBS $SRC_EXE_LIBS $SRC_ENCODER_LIBS $SRC_VMAF_LIBS \
        "$PATCHES_DIR"/*

    if [ ${#SRC_ARCHIVE_PATHS[@]} -eq 0 ]; then
        echo "No source paths found to archive under ${SRC_DIR}."
        exit 1
    fi
    echo "archive paths: ${#SRC_ARCHIVE_PATHS[@]}"

    if command -v 7z >/dev/null 2>&1; then
        7z a -y -t7z -mx=9 -mmt=off -x\!'*.tar.gz' -x\!'*.tar.bz2' -x\!'*.zip' -x\!'*.tar.xz' -xr\!'.git' "${SRC_7Z_FILENAME}" \
            "${SRC_ARCHIVE_PATHS[@]}" \
            > /dev/null
        ls -lh "${SRC_DIR}/${SRC_7Z_FILENAME}"
    else
        TAR_FILENAME=${SRC_7Z_FILENAME%.7z}.tar.xz
        echo "7z is not installed; creating ${TAR_FILENAME} (.tar.xz) with tar + xz..."
        rm -f "${TAR_FILENAME}"
        tar -cJf "${TAR_FILENAME}" \
            --exclude='*.tar.gz' --exclude='*.tar.bz2' --exclude='*.zip' --exclude='*.tar.xz' \
            --exclude='.git' --exclude='.git/*' \
            "${SRC_ARCHIVE_PATHS[@]}" \
            > /dev/null || { echo "tar failed"; exit 1; }
        ls -lh "${SRC_DIR}/${TAR_FILENAME}"
    fi
}

if [ "$SRC_ARCHIVE_ONLY" = "TRUE" ]; then
    echo "SRC_ARCHIVE_ONLY=TRUE (skip download/build)"
    create_src_archive
    exit 0
fi

#--- ライブラリバージョン (更新時はここを変更) -----------------
# git clone で最新取得するもの (aribb24 / SPIRV-Cross / x264 / x265) は含めない
VER_FFMPEG="9.1"
VER_FFMPEG4="4.4.8"
VER_ZLIB="1.4"
VER_LIBPNG="1.6.59"
VER_BZIP2="1.0.8"
VER_XZ="5.8.4"
VER_EXPAT="2.10.0"
VER_FREETYPE="2.11.0"          # 2.12.1はダメ
VER_LIBICONV="1.16"
VER_FONTCONFIG="2.12.6"        # 2.12.6でないといろいろ面倒 -> 2.12.1もだめ, 2.13.0もだめ
VER_FONTCONFIG_SHA256="064b9ebf060c9e77011733ac9dc0e2ce92870b574cca2405e11f5353a683c334"
VER_FRIBIDI="1.0.18"
VER_HARFBUZZ="15.2.0"
VER_LIBUNIBREAK="8.0.1"
VER_LIBASS="0.17.5"
VER_LIBASS_X86="0.14.0"        # x86向け
VER_LIBOGG="1.3.6"
VER_LIBVORBIS="1.3.7"
VER_OPUS="1.6.1"
VER_SPEEX="1.2.1"
VER_LAME="4.0"
VER_TWOLAME="0.4.0"
VER_LIBSNDFILE="1.2.2"
VER_SOXR="0.1.3"
VER_LIBXML2="2.15.4"
VER_LIBBLURAY="1.5.0"
VER_LIBARIBCAPTION="1.1.2"
VER_LIBVPL="2.17.0"
VER_LIBMFX="1.35.1"
VER_NV_CODEC_HEADERS="13.1.15.0"
if [ "$FOR_AMTK" = "TRUE" ]; then
    # FFmpeg 4.0.2 の ffnvcodec 検査は dynlink_cuviddec.h を要求する。
    # build_dep.sh と同じ n12.2.72.0 を使う。
    VER_NV_CODEC_HEADERS="12.2.72.0"
fi
VER_LIBVPX="1.17.0"
VER_DAV1D="1.5.5"
VER_LIBXXHASH="0.8.4"
VER_GLSLANG="16.6.0"
VER_SHADERC="2026.4"
VER_DOVI_TOOL="2.3.4"
VER_LIBJPEG_TURBO="3.2.1"
VER_LCMS2="2.20"
VER_VULKAN_LOADER="1.4.369"
VER_ZIMG="3.0.6"
VER_LIBPLACEBO="7.387.0"
VER_VVENC="1.14.0"
VER_SVT_AV1="4.3.1"
VER_XVIDCORE="1.3.7"
VER_VMAF="3.2.1"

if [ "$TARGET_ARCH" = "x86" ]; then
    VER_LIBASS="${VER_LIBASS_X86}"
fi

# --- 診断用の最小構成 ---
if [ "$FOR_PROBE" = "TRUE" ]; then
    # 通常ビルドと同じ版のアーカイブから展開し、共有するソースにはパッチを当てない。
    archive="ffmpeg-${VER_FFMPEG}.tar.xz"
    (
        flock 9
        download_archive "$archive" "https://ffmpeg.org/releases/${archive}"
    ) 9>"$SRC_DIR/.ffmpeg-download.lock"
    mkdir -p "$BUILD_DIR/$TARGET_ARCH"
    work_dir=$(mktemp -d "$BUILD_DIR/$TARGET_ARCH/work.XXXXXXXX")
    trap 'find "$work_dir" -depth -delete' EXIT
    tar xf "$SRC_DIR/$archive" -C "$work_dir"
    ffmpeg_source="$work_dir/ffmpeg-${VER_FFMPEG}"

    FFMPEG_PROBE_FLAGS=(
        "--prefix=${INSTALL_DIR}"
        --enable-version3 --disable-everything --disable-autodetect
        --disable-programs --disable-network --disable-doc --disable-debug
        --enable-static --disable-shared --enable-pthreads
        --disable-swscale
    )
    if [ "$TARGET_BUILD" = "probe_vaapi" ]; then
        # 診断でハードウェアの符号化経路を開くために必要なエンコーダーを組み込む。
        FFMPEG_PROBE_FLAGS+=(--enable-vaapi --enable-libdrm
            --enable-encoder=h264_vaapi,hevc_vaapi,av1_vaapi,vp9_vaapi)
        if [ -n "${LIBVA_BUILD_PREFIX:-}" ]; then
            patch -d "$ffmpeg_source" -p1 < "$SCRIPT_DIR/patches/ffmpeg_libva_legacy_runtime.diff"
            export PKG_CONFIG_PATH="${LIBVA_BUILD_PREFIX}/lib/pkgconfig${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"
            FFMPEG_PROBE_FLAGS+=(--extra-libs=-ldl)
        fi
    fi

    mkdir "$work_dir/obj"
    cd "$work_dir/obj"
    "$ffmpeg_source/configure" "${FFMPEG_PROBE_FLAGS[@]}"
    make -j"$NJOBS"
    make install
    if [ "$TARGET_BUILD" = "probe_vaapi" ] && [ -n "${LIBVA_BUILD_PREFIX:-}" ]; then
        # 互換パッチが使うdlsymの依存を静的リンク先にも伝える。
        sed -i 's/^Libs.private:.*/& -ldl/' \
            "$INSTALL_DIR/lib/pkgconfig/libavcodec.pc" "$INSTALL_DIR/lib/pkgconfig/libavutil.pc"
    fi
    install -D -m 644 -t "$INSTALL_DIR/share/licenses/ffmpeg" \
        "$ffmpeg_source/COPYING.LGPLv3" "$ffmpeg_source/COPYING.GPLv3"
    echo "FFmpegの診断用ビルド完了: ${INSTALL_DIR}"
    exit 0
fi

#--- ソースのダウンロード ---------------------------------------
if [ "$FOR_AMTK" = "TRUE" ]; then
    if [ ! -f "ffmpeg_amtk/configure" ]; then
        rm -rf ffmpeg_amtk
        git clone --depth 1 -b amatsukaze https://github.com/nekopanda/FFmpeg.git ffmpeg_amtk
    elif [ "$UPDATE_FFMPEG" != "FALSE" ]; then
        git -C ffmpeg_amtk fetch --depth 1 origin amatsukaze
        git -C ffmpeg_amtk reset --hard FETCH_HEAD
    fi
elif [ "$FOR_FFMPEG4" = "TRUE" ]; then
    if [ ! -d "ffmpeg" ]; then
        download_archive "ffmpeg-${VER_FFMPEG4}.tar.xz" "https://ffmpeg.org/releases/ffmpeg-${VER_FFMPEG4}.tar.xz"
        tar xf ffmpeg-${VER_FFMPEG4}.tar.xz
        mv ffmpeg-${VER_FFMPEG4} ffmpeg
    fi
else
    if [ ! -d "ffmpeg" ]; then
        UPDATE_FFMPEG="TRUE"
    elif [ $UPDATE_FFMPEG != "FALSE" ]; then
        # -u 指定時のみ再ダウンロード（既存 tar を捨てる）
        rm -f "ffmpeg-${VER_FFMPEG}.tar.xz"
    fi
    if [ $UPDATE_FFMPEG != "FALSE" ]; then
        #git clone --depth 1 --branch release/9.0 --single-branch \
        #    https://github.com/FFmpeg/FFmpeg.git ffmpeg
        # ダウンロード成功後に差し替える（失敗時に既存ソースを消さない）
        download_archive "ffmpeg-${VER_FFMPEG}.tar.xz" "https://ffmpeg.org/releases/ffmpeg-${VER_FFMPEG}.tar.xz"
        rm -rf ffmpeg
        tar xf ffmpeg-${VER_FFMPEG}.tar.xz
        mv ffmpeg-${VER_FFMPEG} ffmpeg
    fi
fi

if should_build ZLIB && [ ! -d "zlib-${VER_ZLIB}" ]; then
    download_archive "zlib-${VER_ZLIB}.tar.xz" "https://github.com/madler/zlib/releases/download/v${VER_ZLIB}/zlib-${VER_ZLIB}.tar.xz"
    tar xf zlib-${VER_ZLIB}.tar.xz
fi

if should_build LIBPNG && [ ! -d "libpng-${VER_LIBPNG}" ]; then
    download_archive "libpng-${VER_LIBPNG}.tar.xz" "https://download.sourceforge.net/libpng/libpng-${VER_LIBPNG}.tar.xz"
    tar xf libpng-${VER_LIBPNG}.tar.xz
fi

if should_build BZIP2 && [ ! -d "bzip2-${VER_BZIP2}" ]; then
    download_archive "bzip2-${VER_BZIP2}.tar.gz" "https://github.com/libarchive/bzip2/archive/refs/tags/bzip2-${VER_BZIP2}.tar.gz"
    tar xf bzip2-${VER_BZIP2}.tar.gz
    # GitHub archive extracts as bzip2-bzip2-VERSION
    if [ -d "bzip2-bzip2-${VER_BZIP2}" ] && [ ! -d "bzip2-${VER_BZIP2}" ]; then
        mv "bzip2-bzip2-${VER_BZIP2}" "bzip2-${VER_BZIP2}"
    fi
fi

if should_build LZMA && [ ! -d "xz-${VER_XZ}" ]; then
    download_archive "xz-${VER_XZ}.tar.xz" "https://github.com/tukaani-project/xz/releases/download/v${VER_XZ}/xz-${VER_XZ}.tar.xz"
    tar xf xz-${VER_XZ}.tar.xz
fi

if should_build EXPAT && [ ! -d "expat-${VER_EXPAT}" ]; then
    download_archive "expat-${VER_EXPAT}.tar.xz" "https://github.com/libexpat/libexpat/releases/download/R_${VER_EXPAT//./_}/expat-${VER_EXPAT}.tar.xz"
    tar xf expat-${VER_EXPAT}.tar.xz
fi

# freetype-2.12.1はダメ
if should_build FREETYPE && [ ! -d "freetype-${VER_FREETYPE}" ]; then
    download_archive "freetype-${VER_FREETYPE}.tar.gz" "https://downloads.sourceforge.net/freetype/freetype-${VER_FREETYPE}.tar.gz"
    tar xf freetype-${VER_FREETYPE}.tar.gz
fi

if should_build LIBICONV && [ ! -d "libiconv-${VER_LIBICONV}" ]; then
    download_archive "libiconv-${VER_LIBICONV}.tar.gz" "https://ftp.gnu.org/pub/gnu/libiconv/libiconv-${VER_LIBICONV}.tar.gz"
    tar xf libiconv-${VER_LIBICONV}.tar.gz
fi

#2.12.6でないといろいろ面倒 -> 2.12.1もだめ, 2.13.0もだめ
if should_build FONTCONFIG && [ ! -d "fontconfig-${VER_FONTCONFIG}" ]; then
    download_archive "fontconfig-${VER_FONTCONFIG}.tar.gz" \
        "https://download.videolan.org/contrib/fontconfig/fontconfig-${VER_FONTCONFIG}.tar.gz" \
        "https://www.freedesktop.org/software/fontconfig/release/fontconfig-${VER_FONTCONFIG}.tar.gz"
    verify_sha256 "fontconfig-${VER_FONTCONFIG}.tar.gz" "${VER_FONTCONFIG_SHA256}"
    tar xf fontconfig-${VER_FONTCONFIG}.tar.gz
fi

if should_build FRIBIDI && [ ! -d "fribidi-${VER_FRIBIDI}" ]; then
    download_archive "fribidi-${VER_FRIBIDI}.tar.xz" "https://github.com/fribidi/fribidi/releases/download/v${VER_FRIBIDI}/fribidi-${VER_FRIBIDI}.tar.xz"
    tar xf fribidi-${VER_FRIBIDI}.tar.xz
fi

#if [ ! -d "graphite2-1.3.14" ]; then
#    wget https://github.com/silnrsi/graphite/releases/download/1.3.14/graphite2-1.3.14.tgz
#    tar xf graphite2-1.3.14.tgz
#fi

if should_build HARFBUZZ && [ ! -d "harfbuzz-${VER_HARFBUZZ}" ]; then
    download_archive "harfbuzz-${VER_HARFBUZZ}.tar.xz" "https://github.com/harfbuzz/harfbuzz/releases/download/${VER_HARFBUZZ}/harfbuzz-${VER_HARFBUZZ}.tar.xz"
    tar xf harfbuzz-${VER_HARFBUZZ}.tar.xz
fi

if should_build LIBUNIBREAK && [ ! -d "libunibreak-${VER_LIBUNIBREAK}" ]; then
    download_archive "libunibreak-${VER_LIBUNIBREAK}.tar.gz" "https://github.com/adah1972/libunibreak/releases/download/libunibreak_${VER_LIBUNIBREAK//./_}/libunibreak-${VER_LIBUNIBREAK}.tar.gz"
    tar xf libunibreak-${VER_LIBUNIBREAK}.tar.gz
fi

if should_build LIBASS && [ ! -d "libass-${VER_LIBASS}" ]; then
    download_archive "libass-${VER_LIBASS}.tar.xz" "https://github.com/libass/libass/releases/download/${VER_LIBASS}/libass-${VER_LIBASS}.tar.xz"
    tar xf libass-${VER_LIBASS}.tar.xz
fi

if should_build LIBOGG && [ ! -d "libogg-${VER_LIBOGG}" ]; then
    download_archive "libogg-${VER_LIBOGG}.tar.gz" "https://gitlab.xiph.org/xiph/ogg/-/archive/v${VER_LIBOGG}/libogg-${VER_LIBOGG}.tar.gz"
    tar xf libogg-${VER_LIBOGG}.tar.gz
    mv ogg-v${VER_LIBOGG}-* libogg-${VER_LIBOGG}
fi

if should_build LIBVORBIS && [ ! -d "libvorbis-${VER_LIBVORBIS}" ]; then
    download_archive "libvorbis-${VER_LIBVORBIS}.tar.gz" "https://gitlab.xiph.org/xiph/vorbis/-/archive/v${VER_LIBVORBIS}/libvorbis-${VER_LIBVORBIS}.tar.gz"
    tar xf libvorbis-${VER_LIBVORBIS}.tar.gz
    mv vorbis-v${VER_LIBVORBIS}-* libvorbis-${VER_LIBVORBIS}
fi

if should_build OPUS && [ ! -d "opus-${VER_OPUS}" ]; then
    download_archive "opus-${VER_OPUS}.tar.gz" "https://gitlab.xiph.org/xiph/opus/-/archive/v${VER_OPUS}/opus-${VER_OPUS}.tar.gz"
    tar xf opus-${VER_OPUS}.tar.gz
    mv opus-v${VER_OPUS}-* opus-${VER_OPUS}
fi

if should_build SPEEX && [ ! -d "speex-${VER_SPEEX}" ]; then
    download_archive "speex-${VER_SPEEX}.tar.gz" "https://github.com/xiph/speex/archive/refs/tags/Speex-${VER_SPEEX}.tar.gz"
    tar xf speex-${VER_SPEEX}.tar.gz
    # GitHub archive extracts as speex-Speex-VERSION
    if [ -d "speex-Speex-${VER_SPEEX}" ] && [ ! -d "speex-${VER_SPEEX}" ]; then
        mv "speex-Speex-${VER_SPEEX}" "speex-${VER_SPEEX}"
    fi
fi

if should_build LAME && [ ! -d "lame-${VER_LAME}" ]; then
    download_archive "lame-${VER_LAME}.tar.gz" "https://download.sourceforge.net/project/lame/lame/${VER_LAME}/lame-${VER_LAME}.tar.gz"
    tar xf lame-${VER_LAME}.tar.gz
fi

if should_build TWOLAME && [ ! -d "twolame-${VER_TWOLAME}" ]; then
    download_archive "twolame-${VER_TWOLAME}.tar.gz" "https://download.sourceforge.net/project/twolame/twolame/${VER_TWOLAME}/twolame-${VER_TWOLAME}.tar.gz"
    tar xf twolame-${VER_TWOLAME}.tar.gz
fi

if should_build LIBSNDFILE && [ ! -d "libsndfile-${VER_LIBSNDFILE}" ]; then
    download_archive "libsndfile-${VER_LIBSNDFILE}.tar.xz" "https://github.com/libsndfile/libsndfile/releases/download/${VER_LIBSNDFILE}/libsndfile-${VER_LIBSNDFILE}.tar.xz"
    tar xf libsndfile-${VER_LIBSNDFILE}.tar.xz
fi

if should_build SOXR && [ ! -d "soxr-${VER_SOXR}-Source" ]; then
    download_archive "soxr-${VER_SOXR}-Source.tar.xz" "https://download.sourceforge.net/project/soxr/soxr-${VER_SOXR}-Source.tar.xz"
    # MinGW/Windows: archive contains symlink inst-check-soxr-lsr -> inst-check-soxr
    # (symlink appears before its target; tar fails and set -e aborts the script)
    tar xf "soxr-${VER_SOXR}-Source.tar.xz" --exclude="soxr-${VER_SOXR}-Source/inst-check-soxr-lsr"
    # optional install-check helper only; copy instead of symlink
    if [ -f "soxr-${VER_SOXR}-Source/inst-check-soxr" ]; then
        cp -f "soxr-${VER_SOXR}-Source/inst-check-soxr" "soxr-${VER_SOXR}-Source/inst-check-soxr-lsr"
    fi
fi

if should_build LIBXML2 && [ ! -d "libxml2-${VER_LIBXML2}" ]; then
    download_archive "libxml2-${VER_LIBXML2}.tar.gz" "https://github.com/GNOME/libxml2/archive/refs/tags/v${VER_LIBXML2}.tar.gz"
    tar xf libxml2-${VER_LIBXML2}.tar.gz
fi

#if [ ! -d "apache-ant-1.10.6-src.tar.xz" ]; then
#    wget https://archive.apache.org/dist/ant/source/apache-ant-1.10.6-src.tar.xz
#    tar xf apache-ant-1.10.6-src.tar.xz
#fi

if should_build LIBBLURAY && [ ! -d "libbluray-${VER_LIBBLURAY}" ]; then
    download_archive "libbluray-${VER_LIBBLURAY}.tar.xz" "https://download.videolan.org/pub/videolan/libbluray/${VER_LIBBLURAY}/libbluray-${VER_LIBBLURAY}.tar.xz"
    tar xf libbluray-${VER_LIBBLURAY}.tar.xz
fi

if should_build ARIBB24 && [ ! -d "aribb24-master" ]; then
    download_archive "master.zip" "https://github.com/nkoriyama/aribb24/archive/master.zip"
    mv master.zip aribb24-master.zip
    unzip aribb24-master.zip
fi

if should_build LIBARIBCAPTION && [ ! -d "libaribcaption-${VER_LIBARIBCAPTION}" ]; then
    download_archive "libaribcaption-${VER_LIBARIBCAPTION}.tar.gz" "https://github.com/xqq/libaribcaption/archive/refs/tags/v${VER_LIBARIBCAPTION}.tar.gz"
    tar xf libaribcaption-${VER_LIBARIBCAPTION}.tar.gz
fi

if should_build LIBVPL && [ ! -d "libvpl-${VER_LIBVPL}" ]; then
    download_archive "libvpl-${VER_LIBVPL}.tar.gz" "https://github.com/intel/libvpl/archive/refs/tags/v${VER_LIBVPL}.tar.gz"
    tar xf libvpl-${VER_LIBVPL}.tar.gz
fi

if should_build LIBMFX && [ ! -d "mfx_dispatch-${VER_LIBMFX}" ]; then
    download_archive "mfx_dispatch-${VER_LIBMFX}.tar.gz" "https://github.com/lu-zero/mfx_dispatch/archive/refs/tags/${VER_LIBMFX}.tar.gz"
    tar xf "mfx_dispatch-${VER_LIBMFX}.tar.gz"
fi

if should_build NV_CODEC_HEADERS && [ ! -d "nv-codec-headers-${VER_NV_CODEC_HEADERS}" ]; then
    download_archive "nv-codec-headers-${VER_NV_CODEC_HEADERS}.tar.gz" "https://github.com/FFmpeg/nv-codec-headers/releases/download/n${VER_NV_CODEC_HEADERS}/nv-codec-headers-${VER_NV_CODEC_HEADERS}.tar.gz"
    tar xf nv-codec-headers-${VER_NV_CODEC_HEADERS}.tar.gz
fi

if should_build LIBVPX && [ ! -d "libvpx-${VER_LIBVPX}" ]; then
    download_archive "libvpx-${VER_LIBVPX}.tar.gz" "https://github.com/webmproject/libvpx/archive/refs/tags/v${VER_LIBVPX}.tar.gz"
    tar xf libvpx-${VER_LIBVPX}.tar.gz
fi

# if [ ! -d "gperf-3.0.4" ]; then
    # wget http://ftp.gnu.org/gnu/gperf/gperf-3.0.4.tar.gz
    # tar xf gperf-3.0.4.tar.gz
# fi

# if [ ! -d "gmp-6.1.0" ]; then
    # wget https://gmplib.org/download/gmp/gmp-6.1.0.tar.xz --no-check-certificate
    # tar xf gmp-6.1.0.tar.xz
# fi

# if [ ! -d "nettle-2.7.1" ]; then
    # wget ftp://ftp.gnu.org/gnu/nettle/nettle-2.7.1.tar.gz
    # tar xf nettle-2.7.1.tar.gz
# fi

# if [ ! -d "gnutls-3.3.19" ]; then
    # wget ftp://ftp.gnutls.org/gcrypt/gnutls/v3.4/gnutls-3.3.19.tar.xz
    # tar xf gnutls-3.3.19.tar.xz
# fi

if should_build DAV1D && [ ! -d "dav1d-${VER_DAV1D}" ]; then
    download_archive "dav1d-${VER_DAV1D}.tar.gz" "https://github.com/videolan/dav1d/archive/refs/tags/${VER_DAV1D}.tar.gz" "https://code.videolan.org/videolan/dav1d/-/archive/${VER_DAV1D}/dav1d-${VER_DAV1D}.tar.gz"
    tar xf dav1d-${VER_DAV1D}.tar.gz
fi

if should_build LIBXXHASH && [ ! -d "libxxhash-${VER_LIBXXHASH}" ]; then
    download_archive "libxxhash-${VER_LIBXXHASH}.tar.gz" "https://github.com/Cyan4973/xxHash/archive/refs/tags/v${VER_LIBXXHASH}.tar.gz"
    tar xf libxxhash-${VER_LIBXXHASH}.tar.gz
    mv xxHash-${VER_LIBXXHASH} libxxhash-${VER_LIBXXHASH}
fi

if should_build GLSLANG && [ ! -d "glslang-${VER_GLSLANG}" ]; then
    download_archive "glslang-${VER_GLSLANG}.tar.gz" "https://github.com/KhronosGroup/glslang/archive/refs/tags/${VER_GLSLANG}.tar.gz"
    tar xf glslang-${VER_GLSLANG}.tar.gz
fi

if should_build SHADERC; then
    if [ ! -d "shaderc" ]; then
        # --depth 1 のまま checkout tags/... するとタグが取れないため、ブランチ指定で clone する
        git clone --depth 1 --branch "v${VER_SHADERC}" https://github.com/google/shaderc shaderc
        cd shaderc && "${PYTHON_BIN}" ./utils/git-sync-deps && cd ..
    elif [ ! -d "shaderc/third_party/spirv-tools" ] || [ ! -d "shaderc/third_party/spirv-headers" ]; then
        cd shaderc && "${PYTHON_BIN}" ./utils/git-sync-deps && cd ..
    fi
fi

if should_build SPIRV_CROSS && [ ! -d "SPIRV-Cross" ]; then
    git clone --depth 1 https://github.com/KhronosGroup/SPIRV-Cross.git
fi

if should_build DOVI_TOOL && [ ! -d "dovi_tool-${VER_DOVI_TOOL}" ]; then
    download_archive "dovi_tool-${VER_DOVI_TOOL}.tar.gz" "https://github.com/quietvoid/dovi_tool/archive/refs/tags/${VER_DOVI_TOOL}.tar.gz"
    tar xf dovi_tool-${VER_DOVI_TOOL}.tar.gz
fi

if should_build LIBJPEG_TURBO && [ ! -d "libjpeg-turbo-${VER_LIBJPEG_TURBO}" ]; then
    download_archive "libjpeg-turbo-${VER_LIBJPEG_TURBO}.tar.gz" "https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/${VER_LIBJPEG_TURBO}/libjpeg-turbo-${VER_LIBJPEG_TURBO}.tar.gz"
    tar xf libjpeg-turbo-${VER_LIBJPEG_TURBO}.tar.gz
fi

if should_build LCMS2 && [ ! -d "lcms2-${VER_LCMS2}" ]; then
    download_archive "lcms2-${VER_LCMS2}.tar.gz" "https://github.com/mm2/Little-CMS/releases/download/lcms${VER_LCMS2}/lcms2-${VER_LCMS2}.tar.gz"
    tar xf lcms2-${VER_LCMS2}.tar.gz
fi

if should_build VULKAN_LOADER && [ ! -d "Vulkan-Loader-${VER_VULKAN_LOADER}" ]; then
    download_archive "Vulkan-Loader-v${VER_VULKAN_LOADER}.tar.gz" "https://github.com/KhronosGroup/Vulkan-Loader/archive/refs/tags/v${VER_VULKAN_LOADER}.tar.gz"
    tar xf Vulkan-Loader-v${VER_VULKAN_LOADER}.tar.gz
fi

if should_build ZIMG && [ ! -d "zimg-${VER_ZIMG}" ]; then
    download_archive "zimg-${VER_ZIMG}.tar.gz" "https://github.com/sekrit-twc/zimg/archive/refs/tags/release-${VER_ZIMG}.tar.gz"
    tar xf zimg-${VER_ZIMG}.tar.gz
    mv zimg-release-${VER_ZIMG} zimg-${VER_ZIMG}
fi

# 依存関係は以下の通り
# [ libjpeg -> lcms2 ], shaderc, SPIRV-Cross, dovi_tool, libxxhash, vulkan-loader -> libplacebo
# shadercがあればglslangは不要
if should_build LIBPLACEBO && [ ! -d "libplacebo" ]; then
    # --depth 1 のまま checkout tags/... するとタグが取れないため、ブランチ指定で clone する
    git clone --depth 1 --branch "v${VER_LIBPLACEBO}" --recursive https://code.videolan.org/videolan/libplacebo
fi

if should_build VVENC && [ ! -d "vvenc-${VER_VVENC}" ]; then
    download_archive "vvenc-v${VER_VVENC}.tar.gz" "https://github.com/fraunhoferhhi/vvenc/archive/refs/tags/v${VER_VVENC}.tar.gz"
    tar xf vvenc-v${VER_VVENC}.tar.gz
fi

if should_build SVT_AV1 && [ ! -d "svt-av1" ]; then
    # 公式リポジトリは GitHub。タグ vX.Y.Z の展開ディレクトリは SVT-AV1-X.Y.Z
    download_archive "SVT-AV1-${VER_SVT_AV1}.tar.gz" "https://github.com/AOMediaCodec/SVT-AV1/archive/refs/tags/v${VER_SVT_AV1}.tar.gz"
    tar xf SVT-AV1-${VER_SVT_AV1}.tar.gz
    mv SVT-AV1-${VER_SVT_AV1} svt-av1
fi

if should_build XVIDCORE && [ ! -d "xvidcore" ]; then
    download_archive "xvidcore-${VER_XVIDCORE}.tar.gz" "https://downloads.xvid.com/downloads/xvidcore-${VER_XVIDCORE}.tar.gz"
    tar xf xvidcore-${VER_XVIDCORE}.tar.gz
fi
if should_build X264 && [ ! -d "x264" ]; then
    git clone --depth 1 https://code.videolan.org/videolan/x264.git
fi
if should_build X265 && [ ! -d "x265" ]; then
    git clone --depth 1 https://bitbucket.org/multicoreware/x265_git.git x265
fi

# --- 出力先を準備 --------------------------------------
if [ $BUILD_ALL != "FALSE" ]; then
    rm -rf $BUILD_DIR/$TARGET_ARCH
fi

if [ ! -d $BUILD_DIR/$TARGET_ARCH ]; then
    mkdir $BUILD_DIR/$TARGET_ARCH
fi
cd $BUILD_DIR/$TARGET_ARCH
FFMPEG_SRC_TREE="$SRC_DIR/ffmpeg"
if [ "$FOR_AMTK" = "TRUE" ]; then
    FFMPEG_SRC_TREE="$SRC_DIR/ffmpeg_amtk"
fi
# --- 出力先の古いデータを削除 ----------------------
if [ $UPDATE_FFMPEG != "FALSE" ] && [ -d ffmpeg_test ]; then
    rm -rf ffmpeg_test
fi
if [ ! -d ffmpeg_test ]; then
    cp -r "$FFMPEG_SRC_TREE" ffmpeg_test
fi

if [ -d "$FFMPEG_WORK_DIR" ]; then
    rm -rf "$FFMPEG_WORK_DIR"
fi
cp -r "$FFMPEG_SRC_TREE" "$FFMPEG_WORK_DIR"

if [ "$FOR_AMTK" = "TRUE" ]; then
    cd "$FFMPEG_WORK_DIR"
    # binutils 2.41 以降で x86 inline asm の shift 即値が拒否されるため。
    echo "Patch ffmpeg_amtk_binutils241.diff..."
    patch -p1 < "$PATCHES_DIR/ffmpeg_amtk_binutils241.diff"
fi

if [ $ADD_TLVMMT = "TRUE" ]; then
    cd "$FFMPEG_WORK_DIR"
    echo "Patch ffmpeg_tlvmmt.diff..."
    patch -p1 < $PATCHES_DIR/ffmpeg_tlvmmt.diff
    echo "Patch ffmpeg_tlvmmt_asset_group_desc.diff..."
    patch -p1 < $PATCHES_DIR/ffmpeg_tlvmmt_asset_group_desc.diff
    read -p "Check patch and hit enter: "
fi

if [ "$ENABLE_V4L2_MULTIPLANAR" = "TRUE" ]; then
    cd "$FFMPEG_WORK_DIR"
    echo "Patch v4l2_multiplanar.patch..."
    patch -p1 < $PATCHES_DIR/v4l2_multiplanar.patch
fi

if [ "${BUILD_LIB_LIBVMAF}" = "TRUE" ]; then
    cd "$FFMPEG_WORK_DIR"
    echo "Patch ffmpeg_libvmaf_cuda_yuv420p10le.diff..."
    patch -p1 < "$PATCHES_DIR/ffmpeg_libvmaf_cuda_yuv420p10le.diff"
fi

if [ "$MINGWDIR" = "" ] && [ -n "${LIBVA_BUILD_PREFIX:-}" ]; then
    cd "$FFMPEG_WORK_DIR"
    # 新しい libva のヘッダでビルドしても、古い実行時 libva の未提供関数を直接参照しない。
    patch -p1 < "$PATCHES_DIR/ffmpeg_libva_legacy_runtime.diff"
fi
  
  #$BUILD_DIR/src/soxr* $BUILD_DIR/src/nettle* $BUILD_DIR/src/gnutls*


# --- ビルド開始 対象のフォルダがなければビルドを行う -----------
# if [ ! -d "zlib" ]; then
    # cd $BUILD_DIR/$TARGET_ARCH
    # find ../src/ -type d -name "zlib-*" | xargs -i cp -r {} ./zlib
    # cd $BUILD_DIR/$TARGET_ARCH/zlib
    # CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    # CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    # CXXFLAGS="${BUILD_CCFLAGS_SMALL}" \
    # make -f win32/Makefile.gcc
    # rm -f $INSTALL_DIR/lib/libz.a
    # rm -f $INSTALL_DIR/include/zlib.h $INSTALL_DIR/include/zconf.h
    # cp libz.a $INSTALL_DIR/lib/
    # cp zlib.h zconf.h $INSTALL_DIR/include/
# fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build ZLIB && [ ! -d "zlib" ]; then
    find "${SRC_DIR}" -type d -name "zlib-*" | xargs -i cp -r {} ./zlib
    start_build "zlib"
    cd ./zlib
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CXXFLAGS="${BUILD_CCFLAGS_SMALL}" \
    ./configure --static --prefix=$INSTALL_DIR
    make -j$NJOBS && make install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build BZIP2 && [ ! -d "bzip2" ]; then
    find "${SRC_DIR}" -type d -name "bzip2-*" | xargs -i cp -r {} ./bzip2
    start_build "bzip2"
    cd ./bzip2
    if [ "$MINGWDIR" != "" ]; then
        patch -p1 < $PATCHES_DIR/bzip2-makefile.diff
    fi
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CXXFLAGS="${BUILD_CCFLAGS_SMALL}" \
    make -j$NJOBS && make PREFIX=$INSTALL_DIR install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LZMA && [ ! -d "xz" ]; then
    find "${SRC_DIR}" -type d -name "xz-*" | xargs -i cp -r {} ./xz
    start_build "xz"
    cd ./xz
    autoreconf -fvi
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CXXFLAGS="${BUILD_CCFLAGS_SMALL}" \
    ./configure \
      --disable-shared \
      --enable-static \
      --disable-nls \
      --disable-xz \
      --disable-xzdec \
      --disable-lzmadec \
      --disable-lzmainfo \
      --disable-lzma-links \
      --disable-scripts \
      --disable-doc \
      --prefix=$INSTALL_DIR \
      SKIP_WERROR_CHECK=yes
    # libtool が windres に CFLAGS (-Os 等) を渡し失敗するため、w32 リソースをビルド対象から外す
    if [ -f src/liblzma/Makefile ]; then
        sed -i -e 's/[[:space:]]*liblzma_w32res\.lo//g' src/liblzma/Makefile
    fi
    make -j$NJOBS
    make install
fi

if [ "$MINGWDIR" = "" ] && should_build LZMA; then
    if [ ! -f "${INSTALL_DIR}/lib/liblzma.a" ]; then
        echo "静的 liblzma アーカイブが見つかりません: ${INSTALL_DIR}/lib/liblzma.a"
        exit 1
    fi
    normalize_static_liblzma_pc_dir "${INSTALL_DIR}/lib/pkgconfig"
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBPNG && [ ! -d "libpng" ]; then
    find "${SRC_DIR}" -type d -name "libpng-*" | xargs -i cp -r {} ./libpng
    start_build "libpng"
    cd ./libpng
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CXXFLAGS="${BUILD_CCFLAGS_SMALL}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    ./configure \
    --prefix=$INSTALL_DIR \
    --enable-static \
    --disable-shared
    make -j$NJOBS && make install
fi

# cd $BUILD_DIR/$TARGET_ARCH
# if [ ! -d "gperf" ]; then
    # find ../src/ -type d -name "gperf-*" | xargs -i cp -r {} ./gperf
    # start_build "gperf"
    #libiconvにgperf.exeが必要
    #3.0.4必須 (3.1だと、fontconfigでエラーが出る場合がある)
    # cd ./gperf
    # CFLAGS="${BUILD_CCFLAGS}" \
    # CPPFLAGS="${BUILD_CCFLAGS}" \
    # CXXFLAGS="${BUILD_CCFLAGS}" \
    # ./configure \
    # --prefix=$INSTALL_DIR \
    # --enable-static \
    # --disable-shared
    # make -j$NJOBS
    # texがないとのエラーが出るが無視する
    # make install
# fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build EXPAT && [ ! -d "expat" ]; then
    find "${SRC_DIR}" -type d -name "expat-*" | xargs -i cp -r {} ./expat
    start_build "expat"
    cd ./expat
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CXXFLAGS="${BUILD_CCFLAGS_SMALL}" \
    ./configure \
    --prefix=$INSTALL_DIR \
    --enable-static \
    --disable-shared \
    --without-docbook \
    --without-xmlwf \
    --without-examples \
    --without-tests \
    --without-getrandom \
    --disable-maintainer-mode
    make -j$NJOBS && make install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build FREETYPE && [ ! -d "freetype" ]; then
    find "${SRC_DIR}" -type d -name "freetype-*" | xargs -i cp -r {} ./freetype
    start_build "freetype"
    #msys側のzlib(zlib.h, zconf.h, libz.a, libz.pcを消さないとうまくいかない)
    #あるいはconfigure後に、build/unix/unix-cc.mk内の
    #CFLAGSから-IC:/.../MSYS/includeとLDFLAGSの-LC:/.../MSYS/libを消す
    cd ./freetype
    ZLIB_CFLAGS=" -I${INSTALL_DIR}/include" \
    ZLIB_LIBS="-L${INSTALL_DIR}/lib -lz" \
    BZIP2_CFLAGS=" -I${INSTALL_DIR}/include" \
    BZIP2_LIBS="-L${INSTALL_DIR}/lib -lbz2" \
    LIBPNG_CFLAGS=" -I${INSTALL_DIR}/include" \
    LIBPNG_LIBS="-L${INSTALL_DIR}/lib -lpng -lz" \
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CXXFLAGS="${BUILD_CCFLAGS_SMALL}" \
    ./configure \
    --prefix=$INSTALL_DIR \
    --enable-static \
    --disable-shared \
    --with-png=yes \
    --with-zlib=yes \
    --with-bzip2=yes \
    --with-harfbuzz=no \
    --with-brotli=no
    make -j$NJOBS && make install
    if [ "$MINGWDIR" != "" ]; then
        sed -i -e "s/ -lfreetype$/ -lfreetype -liconv -lpng -lbz2 -lz/g" $INSTALL_DIR/lib/pkgconfig/freetype2.pc
    else
        sed -i -e "s/ -lfreetype$/ -lfreetype -lpng -lbz2 -lz/g" $INSTALL_DIR/lib/pkgconfig/freetype2.pc
    fi
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBICONV && [ ! -d "libiconv" ]; then
    find "${SRC_DIR}" -type d -name "libiconv-*" | xargs -i cp -r {} ./libiconv
    start_build "libiconv"
    cd ./libiconv
    if [ "$MINGWDIR" != "" ]; then
        gzip -dc $PATCHES_DIR/libiconv-${VER_LIBICONV}-ja-1.patch.gz | patch -p1
    fi
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS_SMALL} -std=gnu17" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    ./configure \
    --prefix=$INSTALL_DIR \
    --enable-static \
    --disable-shared
    make -j$NJOBS && make install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build FONTCONFIG && [ ! -d "fontconfig" ]; then
    find "${SRC_DIR}" -type d -name "fontconfig-*" | xargs -i cp -r {} ./fontconfig
    start_build "fontconfig"
    FONTCONFIG_LIBICONV_CONF=
    if [ "$MINGWDIR" != "" ]; then
        FONTCONFIG_LIBICONV_CONF="--enable-iconv --with-libiconv=${INSTALL_DIR}"
    fi
    cd ./fontconfig
    autoreconf -fvi
    # リリースアーカイブ同梱の fcblanks.h を使用し、
    # 廃止済みの Unicode.org 生成処理が実行されないようにする
    touch fc-blanks/fcblanks.h
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    FREETYPE_CFLAGS=-I$INSTALL_DIR/include/freetype2 \
    FREETYPE_LIBS="-L$INSTALL_DIR/lib -lfreetype" \
    EXPAT_CFLAGS="-I$INSTALL_DIR/include" \
    EXPAT_LIBS="-L$INSTALL_DIR/lib -lexpat" \
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CXXFLAGS="${BUILD_CCFLAGS_SMALL}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    ./configure \
    --prefix=$INSTALL_DIR \
    --disable-shared \
    --enable-static \
    $FONTCONFIG_LIBICONV_CONF \
    --disable-docs \
    --disable-libxml2
    make -j$NJOBS && make install
    #pkgconfig情報を書き換える
    sed -i -e "s/ -lfontconfig$/ -lfontconfig -lexpat -lpng -lz/g" $INSTALL_DIR/lib/pkgconfig/fontconfig.pc
    if [ "$MINGWDIR" != "" ]; then
        sed -i -e "s/ -lfreetype$/ -lfreetype -liconv -lpng -lz/g" $INSTALL_DIR/lib/pkgconfig/fontconfig.pc
    else
        sed -i -e "s/ -lfreetype$/ -lfreetype -lpng -lz/g" $INSTALL_DIR/lib/pkgconfig/fontconfig.pc
    fi
    sed -i -e "s/^Requires:[ \f\n\r\t]\+freetype2/Requires: freetype2 libpng/g" $INSTALL_DIR/lib/pkgconfig/fontconfig.pc
fi

cd $BUILD_DIR/$TARGET_ARCH
# ディレクトリだけ残って fribidi.pc が無いと、再実行時に libass の configure が失敗する
if should_build FRIBIDI && [ ! -f "$INSTALL_DIR/lib/pkgconfig/fribidi.pc" ]; then
    rm -rf fribidi
    find "${SRC_DIR}" -type d -name "fribidi-*" | xargs -i cp -r {} ./fribidi
    start_build "fribidi"
    cd ./fribidi
    # autotools には man/doc を切る指定が無く、help2man 無しだと make が失敗して
    # fribidi.pc まで届かない。meson は -Ddocs=false -Dbin=false で CLI と man/doc を省略できる。
    # tests も切らないと bin/ に入り、同梱 man のインストール処理が走る。
    CC=gcc \
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    meson setup build \
      --prefix=$INSTALL_DIR \
      --libdir=lib \
      -Dbuildtype=release \
      -Ddefault_library=static \
      -Ddocs=false \
      -Dbin=false \
      -Dtests=false \
      -Dc_args="${BUILD_CCFLAGS_SMALL}"
    ninja -C build install
fi

# cd $BUILD_DIR/$TARGET_ARCH
# if [ ! -d "graphite2" ]; then
#     find ../src/ -type d -name "graphite2-*" | xargs -i cp -r {} ./graphite2
#     cd ./graphite2
#     sed -i '/cmptest/d' tests/CMakeLists.txt
#     sed -i '/cmake_policy(SET CMP0012 NEW)/d' CMakeLists.txt
#     sed -i 's/PythonInterp/Python3/' CMakeLists.txt
#     find . -name CMakeLists.txt | xargs sed -i 's/VERSION 2.8.0 FATAL_ERROR/VERSION 4.0.0/'
#     sed -i '/Font.h/i #include <cstdint>' tests/featuremap/featuremaptest.cpp
#     mkdir build && cd build
#     cmake -G "${CMAKE_GENERATOR}" -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DENABLE_SHARED=OFF -DENABLE_STATIC=ON ..
#     make -j$NJOBS && make install
#     read -p "Check install and hit enter: "
# fi

# x86では、libass.dllのビルド(リンク)に失敗するため、x64でのみビルドする
if should_build HARFBUZZ; then
    cd $BUILD_DIR/$TARGET_ARCH
    if [ ! -d "harfbuzz" ]; then
        find "${SRC_DIR}" -type d -name "harfbuzz-*" | xargs -i cp -r {} ./harfbuzz
        start_build "harfbuzz"
        cd ./harfbuzz
        CC=gcc \
        CXX=g++ \
        PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
        CFLAGS="${BUILD_CCFLAGS_SMALL} -I${INSTALL_DIR}/include" \
        CPPFLAGS="${BUILD_CCFLAGS_SMALL} -I${INSTALL_DIR}/include" \
        LDFLAGS="${BUILD_LDFLAGS} -L${INSTALL_DIR}/lib" \
        meson setup build \
          --prefix=$INSTALL_DIR \
          --libdir=lib \
          -Dbuildtype=release \
          -Ddefault_library=static \
          -Dglib=disabled \
          -Dgobject=disabled \
          -Dcairo=disabled \
          -Dchafa=disabled \
          -Dicu=disabled \
          -Dfreetype=enabled \
          -Dintrospection=disabled \
          -Ddocs=disabled \
          -Dtests=disabled \
          -Dutilities=disabled \
          -Dc_args="${BUILD_CCFLAGS_SMALL}" \
          -Dc_link_args="${BUILD_LDFLAGS}"
        ninja -C build install
    fi
fi
if should_build LIBUNIBREAK; then
    cd $BUILD_DIR/$TARGET_ARCH
    if [ ! -d "libunibreak" ]; then
        find "${SRC_DIR}" -type d -name "libunibreak-*" | xargs -i cp -r {} ./libunibreak
        start_build "libunibreak"
        cd ./libunibreak
        autoreconf -fvi
        CFLAGS="${BUILD_CCFLAGS_SMALL}" \
        CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
        LDFLAGS="${BUILD_LDFLAGS}" \
        ./configure \
        --prefix=$INSTALL_DIR \
        --enable-static \
        --enable-shared=no
        make -j$NJOBS && make install
    fi
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBASS && [ ! -d "libass" ]; then
    find "${SRC_DIR}" -type d -name "libass-${VER_LIBASS}" | xargs -i cp -r {} ./libass
    start_build "libass"
    cd ./libass
    autoreconf -fvi
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS_SMALL} -I${INSTALL_DIR}/include" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL} -I${INSTALL_DIR}/include" \
    LDFLAGS="${BUILD_LDFLAGS} -L${INSTALL_DIR}/lib" \
    ./configure \
    --prefix=$INSTALL_DIR \
    --enable-static \
    --enable-shared=no
    make -j$NJOBS && make install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBASS_DLL && [ ! -d "libass_dll" ]; then
    find "${SRC_DIR}" -type d -name "libass-${VER_LIBASS}" | xargs -i cp -r {} ./libass_dll
    start_build "libass_dll"
    cd $BUILD_DIR/$TARGET_ARCH/libass_dll
    autoreconf -fvi
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CC="gcc -static-libgcc -static-libstdc++" \
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    LDFLAGS="-L${INSTALL_DIR}/lib -static-libgcc -static-libstdc++" \
    ./configure \
    --prefix=$INSTALL_DIR \
    --enable-static=no \
    --enable-shared=yes
    #実行したコマンドを出力するように (新しめの libass はトップレベル Makefile)
    if [ -f libass/Makefile ]; then
        sed -i -e 's/AM_DEFAULT_VERBOSITY = 0/AM_DEFAULT_VERBOSITY = 1/g' libass/Makefile
    elif [ -f Makefile ]; then
        sed -i -e 's/AM_DEFAULT_VERBOSITY = 0/AM_DEFAULT_VERBOSITY = 1/g' Makefile
    fi
    # libtool は静的依存のみだと DLL を諦めるため、オブジェクト生成まで make し、DLL は手動リンクする
    make -j$NJOBS || true
    cd libass
    # libass 0.17+ は noinst の libass_internal.a を生成する。
    # x86向け 0.14 には無いため、コンパイル済み .o から同等のアーカイブを作る。
    if [ ! -f .libs/libass_internal.a ]; then
        LIBASS_OBJS=$(find . -name '*.o' -path '*/.libs/*' 2>/dev/null | sort)
        if [ -z "${LIBASS_OBJS}" ]; then
            echo "libass object files were not produced."
            exit 1
        fi
        mkdir -p .libs
        ar cr .libs/libass_internal.a ${LIBASS_OBJS}
        ranlib .libs/libass_internal.a
    fi
    if [ ! -f .libs/libass_internal.a ]; then
        echo "libass_internal.a was not produced."
        exit 1
    fi
    # harfbuzz/libunibreak は x86 ではビルドしない
    LIBASS_STATIC_DEPS=""
    if [ "${BUILD_LIB_HARFBUZZ}" = "TRUE" ]; then
        LIBASS_STATIC_DEPS="${LIBASS_STATIC_DEPS} -lharfbuzz"
    fi
    if [ "${BUILD_LIB_LIBUNIBREAK}" = "TRUE" ]; then
        LIBASS_STATIC_DEPS="${LIBASS_STATIC_DEPS} -lunibreak"
    fi
    LIBASS_STATIC_DEPS="${LIBASS_STATIC_DEPS} -lfribidi -lfontconfig -lexpat -lfreetype -lpng16 -lbz2 -lz -liconv"
    # DLL 番号は libtool の current-age (0.17.5: 13-4=9, 0.14.0: 9-0=9)
    LIBASS_DLL_SONAME=libass-9
    gcc -shared -o .libs/${LIBASS_DLL_SONAME}.dll \
      -Wl,--whole-archive .libs/libass_internal.a -Wl,--no-whole-archive \
      -Wl,--output-def,.libs/${LIBASS_DLL_SONAME}.dll.def \
      -Wl,--enable-auto-image-base \
      -static-libgcc \
      -L${INSTALL_DIR}/lib \
      -Wl,-Bstatic ${LIBASS_STATIC_DEPS} \
      -Wl,-Bdynamic -lm -lgdi32 -ldwrite

    LIBASS_DLL_PATH=.libs/${LIBASS_DLL_SONAME}.dll
    LIBASS_DEF_FILENAME=.libs/${LIBASS_DLL_SONAME}.dll.def
    cp -f "${LIBASS_DEF_FILENAME}" ./${LIBASS_DLL_SONAME}.def
    LIBASS_DEF_FILENAME=${LIBASS_DLL_SONAME}.def
    # ordinal のみ除去 (x86 の stdcall 装飾 @N や @Symbol@N を壊さない)
    sed -i -e 's/ @[0-9][0-9]*//g' "${LIBASS_DEF_FILENAME}"
    LIBASS_LIB_FILENAME=${LIBASS_DLL_SONAME}.lib
    if [ -n "${MSVC_LIB_EXE:-}" ]; then
        "${MSVC_LIB_EXE}" -machine:$TARGET_ARCH -def:$LIBASS_DEF_FILENAME -out:$LIBASS_LIB_FILENAME
    elif command -v lib.exe >/dev/null 2>&1; then
        lib.exe -machine:$TARGET_ARCH -def:$LIBASS_DEF_FILENAME -out:$LIBASS_LIB_FILENAME
    else
        dlltool -d "$LIBASS_DEF_FILENAME" -l "$LIBASS_LIB_FILENAME" -D "${LIBASS_DLL_SONAME}.dll"
    fi
    cp "${LIBASS_DLL_PATH}" .
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build OPUS && [ ! -d "opus" ]; then
    find "${SRC_DIR}" -type d -name "opus-*" | xargs -i cp -r {} ./opus
    start_build "opus"
    cd ./opus
    autoreconf -fvi
    CFLAGS="${BUILD_CCFLAGS} -fno-tree-vectorize -fno-fast-math" \
    CPPFLAGS="${BUILD_CCFLAGS} -fno-tree-vectorize -fno-fast-math" \
    CXXFLAGS="${BUILD_CCFLAGS} -fno-tree-vectorize -fno-fast-math" \
    ./configure \
    --prefix=$INSTALL_DIR \
    --enable-static=yes \
    --enable-shared=no \
    --disable-doc \
    --disable-extra-programs
    make -j$NJOBS && make install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBOGG && [ ! -d "libogg" ]; then
    find "${SRC_DIR}" -type d -name "libogg-*" | xargs -i cp -r {} ./libogg
    start_build "libogg"
    cd ./libogg
    autoreconf -fvi
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    ./configure --prefix=$INSTALL_DIR \
        --disable-shared
    make -j$NJOBS && make install-strip
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBVORBIS && [ ! -d "libvorbis" ]; then
    find "${SRC_DIR}" -type d -name "libvorbis-*" | xargs -i cp -r {} ./libvorbis
    start_build "libvorbis"
    cd ./libvorbis
    autoreconf -fvi
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    ./configure --prefix=$INSTALL_DIR \
        --disable-shared
    make -j$NJOBS && make install-strip
    sed -i -e "s/^Requires.private/Requires/g" $INSTALL_DIR/lib/pkgconfig/vorbis.pc
    sed -i -e "s/^Requires.private/Requires/g" $INSTALL_DIR/lib/pkgconfig/vorbisfile.pc
    sed -i -e "s/^Requires.private/Requires/g" $INSTALL_DIR/lib/pkgconfig/vorbisenc.pc
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build SPEEX && [ ! -d "speex" ]; then
    find "${SRC_DIR}" -type d -name "speex-*" | xargs -i cp -r {} ./speex
    start_build "speex"
    cd ./speex
    autoreconf -fvi
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    ./configure --prefix=$INSTALL_DIR \
        --disable-shared
    make -j$NJOBS
    make install-strip
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LAME && [ ! -d "lame" ]; then
    find "${SRC_DIR}" -type d -name "lame-*" | xargs -i cp -r {} ./lame
    start_build "lame"
    cd ./lame
    # LAME 4.0以降はHAVE_LANGINFO_H非存在時のフォールバックが本体に入っているため、MinGW向けparse.cパッチは不要
    # GCC 16 では frontend/parse.c が型エラーで落ちるため、ffmpeg向けには frontend を無効化する
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
     ./configure \
     --prefix=$INSTALL_DIR \
     --disable-shared \
     --enable-static \
     --disable-decoder \
     --disable-frontend
    make -j$NJOBS && make install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBSNDFILE && [ ! -d "libsndfile" ]; then
    find "${SRC_DIR}" -type d -name "libsndfile-*" | xargs -i cp -r {} ./libsndfile
    start_build "libsndfile"
    cd ./libsndfile
    # GCC 16 既定の C23 では ALAC 内の bool/false 定義がキーワード衝突するため C17 に固定
    CFLAGS="${BUILD_CCFLAGS} -std=gnu17" \
    CPPFLAGS="${BUILD_CCFLAGS} -std=gnu17" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
     ./configure \
     --prefix=$INSTALL_DIR \
     --disable-shared \
     --enable-static
    make install -j$NJOBS
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build TWOLAME && [ ! -d "twolame" ]; then
    find "${SRC_DIR}" -type d -name "twolame-*" | xargs -i cp -r {} ./twolame
    start_build "twolame"
    cd ./twolame
    if [ "$MINGWDIR" != "" ]; then
        patch -p1 < $PATCHES_DIR/twolame-${VER_TWOLAME}-mingw.diff
    fi
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
     ./configure \
     --prefix=$INSTALL_DIR \
     --disable-shared \
     --enable-static
    make install -j$NJOBS
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build SOXR && [ ! -f "${INSTALL_DIR}/lib/pkgconfig/soxr.pc" ]; then
    rm -rf ./soxr
    find "${SRC_DIR}" -type d -name "soxr-*" | xargs -i cp -r {} ./soxr
    start_build "soxr"
    cd ./soxr
    # soxr 0.1.3 はWIN32でpkg-configファイルを生成しないため、MinGWでも生成する
    sed -i -e 's/elseif (NOT WIN32)/else ()/g' src/CMakeLists.txt
    which cmake
    cmake --version
    cmake -G "${CMAKE_GENERATOR}" \
    -D BUILD_SHARED_LIBS:BOOL=FALSE \
    -D CMAKE_INSTALL_LIBDIR=lib \
    -D CMAKE_C_FLAGS_RELEASE:STRING="${BUILD_CCFLAGS}" \
    -D CMAKE_EXE_LINKER_FLAGS_RELEASE:STRING="${BUILD_LDFLAGS}" \
    -D WITH_OPENMP:BOOL=NO \
    -D BUILD_TESTS:BOOL=NO \
    -D CMAKE_INSTALL_PREFIX=$INSTALL_DIR \
    -D CMAKE_POLICY_VERSION_MINIMUM=3.5 \
    .
    make install -j$NJOBS
    if [ "$MINGWDIR" = "" ]; then
        # Linuxでのstaticリンク時にlibmが必要
        sed -i -e '/^Libs:/ s/$/ -lm/' ${INSTALL_DIR}/lib/pkgconfig/soxr.pc
    fi
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBXML2 && [ ! -d "libxml2" ]; then
    find "${SRC_DIR}" -type d -name "libxml2-*" | xargs -i cp -r {} ./libxml2
    start_build "libxml2"
    cd ./libxml2
    CC=gcc \
    CXX=g++ \
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    meson setup build \
      --prefix=$INSTALL_DIR \
      --libdir=lib \
      --buildtype=release \
      -Ddefault_library=static \
      -Dpython=disabled

    ninja -C build
    ninja -C build install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBBLURAY && [ ! -d "libbluray" ]; then
    find "${SRC_DIR}" -type d -name "libbluray-*" | xargs -i cp -r {} ./libbluray
    start_build "libbluray"
    cd ./libbluray
    # 1.4系からAutotools廃止・Mesonのみ
    # 1.5.0で dec_init は bdpriv_dec_init に改名済み（FFmpeg本体との衝突対策不要）
    CC=gcc \
    CXX=g++ \
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    meson setup build \
      --prefix=$INSTALL_DIR \
      --libdir=lib \
      --buildtype=release \
      -Ddefault_library=static \
      -Dbdj_jar=disabled \
      -Denable_docs=false \
      -Denable_tools=false \
      -Denable_examples=false \
      -Dembed_udfread=true \
      -Dfreetype=enabled \
      -Dfontconfig=enabled \
      -Dlibxml2=enabled \
      --force-fallback-for=libudfread \
      -Dc_args="${BUILD_CCFLAGS_SMALL}" \
      -Dc_link_args="${BUILD_LDFLAGS}"
    ninja -C build
    ninja -C build install
    if [ ! -f "${INSTALL_DIR}/lib/pkgconfig/libbluray.pc" ]; then
        echo "libbluray.pc is missing after install."
        find "${INSTALL_DIR}" -maxdepth 5 -name "libbluray.pc" -print || true
        exit 1
    fi
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build ARIBB24 && [ ! -d "aribb24" ]; then
    find "${SRC_DIR}" -type d -name "aribb24-*" | xargs -i cp -r {} ./aribb24
    start_build "aribb24"
    cd ./aribb24
    autoreconf -fvi
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
     ./configure \
     --prefix=$INSTALL_DIR \
     --disable-shared \
     --enable-static
    make install -j$NJOBS
    sed -i -e 's/Version: 1.0.3/Version: 1.0.4/g' ${INSTALL_DIR}/lib/pkgconfig/aribb24.pc
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBARIBCAPTION && [ ! -d "libaribcaption" ]; then
    find "${SRC_DIR}" -type d -name "libaribcaption-*" | xargs -i cp -r {} ./libaribcaption
    start_build "libaribcaption"
    cd ./libaribcaption
    mkdir build && cd build
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    cmake .. -G "${CMAKE_GENERATOR}" -D CMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DARIBCC_USE_FONTCONFIG=ON -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR
    cmake --build . -j$NJOBS
    cmake --install .
    LIBARIBCAPTION_PC=${INSTALL_DIR}/lib/pkgconfig/libaribcaption.pc
    # 絶対パス指定だとFFmpeg検出でリンク順が崩れるため、-l:libstdc++.a へ正規化
    normalize_static_libstdcxx_pc_dir "$(dirname "$LIBARIBCAPTION_PC")"
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build DAV1D && [ ! -d "dav1d" ]; then
    find "${SRC_DIR}" -type d -name "dav1d-*" | xargs -i cp -r {} ./dav1d
    start_build "dav1d"
    cd ./dav1d
    CC=gcc \
    CXX=g++ \
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    meson setup build \
      --prefix=$INSTALL_DIR \
      --libdir=lib \
      -Dbuildtype=release \
      -Ddefault_library=static \
      -Denable_examples=false \
      -Denable_tests=false \
      -Dc_args="${BUILD_CCFLAGS}"
    ninja -C build install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBVPL && [ ! -d "libvpl" ]; then
    find "${SRC_DIR}" -type d -name "libvpl-*" | xargs -i cp -r {} ./libvpl
    start_build "libvpl"
    cd libvpl
    # MinGW では _MSC_VER が未定義のため wcscpy_s がマクロ化され、windows.h と衝突する
    patch -p1 < "$PATCHES_DIR/libvpl-mingw-wcscpy_s.diff"
    #script/bootstrap
    # MinGW32(32bit)では CMAKE_INSTALL_LIBDIR=lib がソースツリー内の lib/ への絶対パスに
    # 解決されてしまうため、インストール先を明示する
    cmake -G "${CMAKE_GENERATOR}" -B _build -D CMAKE_INSTALL_LIBDIR=$INSTALL_DIR/lib -DBUILD_SHARED_LIBS=OFF -DUSE_MSVC_STATIC_RUNTIME=ON -DCMAKE_BUILD_TYPE=Release -DINSTALL_EXAMPLES=OFF -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR
    cmake --build _build --config Release
    cmake --install _build --config Release
    LIBVPL_PC_DIR=$INSTALL_DIR/lib/pkgconfig
    if [ "$MINGWDIR" = "" ] && [ -f "$LIBSTDCXX_A" ]; then
        sed -i -e "s#^Libs:.*#Libs: -L\${libdir} -lvpl ${LIBSTDCXX_STATIC_FLAGS} -lpthread -ldl#g" $LIBVPL_PC_DIR/vpl.pc
    else
        # -lstdc++ は DLL が選ばれるため -l:libstdc++.a を使う
        sed -i -e "s/-lvpl/-lvpl ${LIBSTDCXX_STATIC_FLAGS}/g" $LIBVPL_PC_DIR/vpl.pc
    fi
    # ffmpegで参照するpkg-configをここで正規化しておく
    normalize_static_libstdcxx_pc_dir "$LIBVPL_PC_DIR"
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBVPX && [ ! -d "libvpx" ]; then
    find "${SRC_DIR}" -type d -name "libvpx-*" | xargs -i cp -r {} ./libvpx
    start_build "libvpx"
    cd ./libvpx
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
     ./configure \
     --prefix=$INSTALL_DIR \
     --disable-shared \
     --enable-static \
     --disable-docs \
     --disable-examples \
     --disable-tools \
     --disable-unit-tests \
     --enable-vp9-highbitdepth \
     --enable-runtime-cpu-detect
    # libvpxのinstallはビルド成果物とヘッダを独立した依存関係として扱うため、
    # ビルドとインストールを同じ並列makeで実行するとヘッダのコピーが競合する。
    make -j$NJOBS
    make install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBMFX && [ ! -d "libmfx" ]; then
    cp -a "${SRC_DIR}/mfx_dispatch-${VER_LIBMFX}" ./libmfx
    start_build "libmfx"
    cd libmfx
    autoreconf -fiv
    # デスクトップ版は libva を見ない。dispatcher は静的にし、実行時にドライバの libmfxhw64.dll を読む。
    lt_cv_deplibs_check_method=pass_all \
    PKG_CONFIG_PATH= \
    CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    CXXFLAGS="${BUILD_CCFLAGS_SMALL}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    ./configure \
        --prefix="$INSTALL_DIR" \
        --disable-shared \
        --enable-static
    make -j$NJOBS
    make install
    sed -E -i -e 's/-lmfx\b/-l:libmfx.a/g' "$INSTALL_DIR/lib/pkgconfig/libmfx.pc"
    normalize_static_libstdcxx_pc_dir "$INSTALL_DIR/lib/pkgconfig"
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build NV_CODEC_HEADERS && [ ! -d "nv-codec-headers" ]; then
    if [ "$FOR_AMTK" = "TRUE" ]; then
        cp -a "${SRC_DIR}/nv-codec-headers-${VER_NV_CODEC_HEADERS}" ./nv-codec-headers
    else
        find "${SRC_DIR}" -type d -name "nv-codec-headers-*" | xargs -i cp -r {} ./nv-codec-headers
    fi
    start_build "nv-codec-headers"
    cd nv-codec-headers
    make PREFIX=$INSTALL_DIR install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBXXHASH && {
    [ ! -f "$INSTALL_DIR/lib/libxxhash.a" ] ||
    [ ! -f "$INSTALL_DIR/include/xxhash.h" ] ||
    ! grep -Fxq "Version: ${VER_LIBXXHASH}" "$INSTALL_DIR/lib/pkgconfig/libxxhash.pc" 2>/dev/null
}; then
    start_build "libxxhash"
    # xxHash 0.8.4ではbuild/cmakeにCMakeLists.txtがあるため、別の場所にビルドする。
    XXHASH_BUILD_DIR="libxxhash/_build-${VER_LIBXXHASH}"
    CC=gcc \
    CXX=g++ \
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    cmake -G "${CMAKE_GENERATOR}" \
      -S "${SRC_DIR}/libxxhash-${VER_LIBXXHASH}/build/cmake" \
      -B "$XXHASH_BUILD_DIR" \
      -DCMAKE_INSTALL_PREFIX="$INSTALL_DIR" \
      -DCMAKE_INSTALL_LIBDIR=lib \
      -DCMAKE_BUILD_TYPE=Release \
      -DBUILD_SHARED_LIBS=OFF \
      -DXXHASH_BUILD_XXHSUM=OFF \
      -DDISPATCH=ON
    cmake --build "$XXHASH_BUILD_DIR" --parallel "$NJOBS"
    cmake --install "$XXHASH_BUILD_DIR"
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build DOVI_TOOL && [ ! -d "dovi_tool" ]; then
    find "${SRC_DIR}" -type d -name "dovi_tool-*" | xargs -i cp -r {} ./dovi_tool
    start_build "dovi_tool"
    cd ./dovi_tool/dolby_vision
    cargo cinstall --target ${CARGOC_TARGET} --release --prefix=$INSTALL_DIR
    # dllを削除し、staticライブラリのみを残す
    if [ "$MINGWDIR" != "" ]; then
        rm $INSTALL_DIR/lib/dovi.dll.a
        rm $INSTALL_DIR/lib/dovi.def
        rm $INSTALL_DIR/bin/dovi.dll
    else
        rm $INSTALL_DIR/lib/libdovi.so*
    fi
    # static link向けにdovi.pcを編集
    LIBDOVI_STATIC_LIBS=`awk -F':' '/^Libs.private:/{print $2}' ${INSTALL_DIR}/lib/pkgconfig/dovi.pc`
    sed -i -e "s/-ldovi/-ldovi ${LIBDOVI_STATIC_LIBS}/g" ${INSTALL_DIR}/lib/pkgconfig/dovi.pc

    #dllからlibファイルを作成
    #cd target/${CARGOC_TARGET}/release
    #DOVI_DLL_FILENAME=dovi.dll
    #DOVI_DEF_FILENAME=dovi.def
    #DOVI_LIB_FILENAME=$(basename $DOVI_DEF_FILENAME .def).lib
    #lib.exe -machine:$TARGET_ARCH -def:$DOVI_DEF_FILENAME -out:$DOVI_LIB_FILENAME
fi

if should_build GLSLANG; then
  cd $BUILD_DIR/$TARGET_ARCH
  if [ ! -d "glslang" ]; then
      find "${SRC_DIR}" -type d -name "glslang-*" | xargs -i cp -r {} ./glslang
      start_build "glslang"
      cd ./glslang
      ./update_glslang_sources.py
      mkdir -p build && cd build
      PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
      CFLAGS="${BUILD_CCFLAGS}" \
      CPPFLAGS="${BUILD_CCFLAGS}" \
      LDFLAGS="${BUILD_LDFLAGS}" \
      cmake ../ -G "${CMAKE_GENERATOR}" -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR -D CMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DINSTALL_GTEST=OFF -DGLSLANG_TESTS=OFF
      make -j$NJOBS && make install
  fi
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBJPEG_TURBO && [ ! -f "libjpeg-turbo/CMakeLists.txt" ]; then
    mkdir -p ./libjpeg-turbo
    cp -r "${SRC_DIR}/libjpeg-turbo-${VER_LIBJPEG_TURBO}/." ./libjpeg-turbo/
    start_build "libjpeg-turbo"
    cd ./libjpeg-turbo
    mkdir -p build && cd build
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    cmake -G "${CMAKE_GENERATOR}" -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR -D CMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DENABLE_SHARED=OFF -DENABLE_STATIC=ON ..
    make -j$NJOBS && make install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LCMS2 && [ ! -d "lcms2" ]; then
    find "${SRC_DIR}" -type d -name "lcms2*" | xargs -i cp -r {} ./lcms2
    start_build "lcms2"
    cd ./lcms2
    CC=gcc \
    CXX=g++ \
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS} -I${INSTALL_DIR}/include" \
    LDFLAGS="${BUILD_LDFLAGS} -L${INSTALL_DIR}/lib" \
    meson build --buildtype release --prefix=$INSTALL_DIR --libdir=lib -Ddefault_library=static -Dprefer_static=true -Dstrip=true -Dthreaded=false -Dfastfloat=false
    ninja -C build install
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build SHADERC && [ ! -d "shaderc" ]; then
    find "${SRC_DIR}" -type d -name "shaderc*" | xargs -i cp -r {} ./shaderc
    start_build "shaderc"
    cd ./shaderc
    if [ ! -d "third_party/spirv-tools" ] || [ ! -d "third_party/spirv-headers" ]; then
        "${PYTHON_BIN}" ./utils/git-sync-deps
    fi
    if [ ! -d "third_party/spirv-tools" ] || [ ! -d "third_party/spirv-headers" ]; then
        echo "shaderc dependencies are missing: third_party/spirv-tools or spirv-headers."
        exit 1
    fi
    if [ "$MINGWDIR" != "" ]; then
        patch -p1 < $PATCHES_DIR/shaderc_add_shaderc_util.diff
    fi
    mkdir build && cd build
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS} -I${INSTALL_DIR}/include" \
    LDFLAGS="${BUILD_LDFLAGS} -L${INSTALL_DIR}/lib" \
    cmake -GNinja -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR -D CMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DBUILD_SHARED_LIBS=OFF -DSHADERC_SKIP_EXAMPLES=ON -DSHADERC_SKIP_TESTS=ON -DSHADERC_SKIP_COPYRIGHT_CHECK=ON -DINSTALL_GTEST=OFF ..
    ninja
    ninja install
    mv -f ${INSTALL_DIR}/lib/pkgconfig/shaderc_static.pc ${INSTALL_DIR}/lib/pkgconfig/shaderc.pc
    if [ "$MINGWDIR" = "" ]; then
        # Linux静的リンク用途では共有ライブラリを除去
        rm -f ${INSTALL_DIR}/lib/libshaderc_shared.so*
    fi
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build SPIRV_CROSS && [ ! -d "SPIRV-Cross" ]; then
    find "${SRC_DIR}" -type d -name "SPIRV-Cross*" | xargs -i cp -r {} ./SPIRV-Cross
    start_build "SPIRV-Cross"
    cd ./SPIRV-Cross
    mkdir build && cd build
    CC=gcc \
    CXX=g++ \
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
    cmake -G "${CMAKE_GENERATOR}" -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR -D CMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DSPIRV_CROSS_ENABLE_TESTS=OFF -DSPIRV_CROSS_SHARED=OFF -DSPIRV_CROSS_CLI=OFF ..
    make -j$NJOBS && make install
    sed -i -e "s/-lspirv-cross-c/-lspirv-cross-c -lspirv-cross-msl -lspirv-cross-hlsl -lspirv-cross-cpp -lspirv-cross-glsl -lspirv-cross-util -lspirv-cross-core -lspirv-cross-reflect ${LIBSTDCXX_STATIC_FLAGS}/g" ${INSTALL_DIR}/lib/pkgconfig/spirv-cross-c.pc
    normalize_static_libstdcxx_pc_dir "${INSTALL_DIR}/lib/pkgconfig"
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build VULKAN_LOADER && [ ! -d "Vulkan-Loader" ]; then
    cp -a "${SRC_DIR}/Vulkan-Loader-${VER_VULKAN_LOADER}" ./Vulkan-Loader
    start_build "Vulkan-Loader"
    cd ./Vulkan-Loader
    patch -p1 < $PATCHES_DIR/vulkan_loader_static.diff
    mkdir build && cd build
    "${PYTHON_BIN}" ../scripts/update_deps.py --no-build
    cd Vulkan-Headers
    cmake -G "${CMAKE_GENERATOR}" -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR -D CMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DVULKAN_HEADERS_ENABLE_MODULE=OFF
    make -j$NJOBS && make install
    cd ..
    CC=gcc \
    CXX=g++ \
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS} -I${INSTALL_DIR}/include -DUNIX=OFF -DSTRSAFE_NO_DEPRECATE" \
    CPPFLAGS="${BUILD_CCFLAGS} -I${INSTALL_DIR}/include -DUNIX=OFF -DSTRSAFE_NO_DEPRECATE" \
    LDFLAGS="${BUILD_LDFLAGS} -L${INSTALL_DIR}/lib" \
    VULKAN_WSI_OPTIONS=""
    if [ "$MINGWDIR" = "" ]; then
        # Linux静的リンク用: X11/Wayland系WSI依存を無効化し、X11ヘッダ依存を避ける
        VULKAN_WSI_OPTIONS="-DBUILD_WSI_XCB_SUPPORT=OFF -DBUILD_WSI_XLIB_SUPPORT=OFF -DBUILD_WSI_WAYLAND_SUPPORT=OFF -DBUILD_WSI_DIRECTFB_SUPPORT=OFF"
    fi
    cmake -G "${CMAKE_GENERATOR}" -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR -D CMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTS=OFF -DUNIX=OFF -DVULKAN_HEADERS_INSTALL_DIR=${INSTALL_DIR} ${VULKAN_WSI_OPTIONS} ..
    make -j$NJOBS && make install
    if [ "$MINGWDIR" = "" ]; then
        # 静的リンク用途では libvulkan.a を優先させるため共有ライブラリを除去
        test -f "${INSTALL_DIR}/lib/libvulkan.a"
        rm -f ${INSTALL_DIR}/lib/libvulkan.so*
    fi
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build LIBPLACEBO && [ ! -d "libplacebo" ]; then
    find "${SRC_DIR}" -type d -name "libplacebo*" | xargs -i cp -r {} ./libplacebo
    start_build "libplacebo"
    cd ./libplacebo
    if [ "$MINGWDIR" != "" ]; then
        patch -p1 < $PATCHES_DIR/libplacebo_use_shaderc_combined.diff
        patch -p1 < $PATCHES_DIR/libplacebo_d3d11_build.diff
        patch -p1 < $PATCHES_DIR/libplacebo_win32_alloc_alignment.diff
    fi
    if [ "$MINGWDIR" = "" ]; then
        LIBPLACEBO_D3D11_OPT="-Dd3d11=disabled"
    else
        LIBPLACEBO_D3D11_OPT="-Dd3d11=enabled"
    fi
    CC=gcc \
    CXX=g++ \
    PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    CFLAGS="${BUILD_CCFLAGS}" \
    CPPFLAGS="${BUILD_CCFLAGS} -I${INSTALL_DIR}/include" \
    LDFLAGS="${BUILD_LDFLAGS} -L${INSTALL_DIR}/lib" \
    meson build --buildtype release --prefix=$INSTALL_DIR --libdir=lib ${LIBPLACEBO_D3D11_OPT} -Ddefault_library=static -Dprefer_static=true -Dstrip=true -Ddemos=false -Dtests=false
    ninja -C build install
    #下記のように変更しないと適切にリンクできない
    # C:/mingw64/mingw64/lib/libshlwapi.a -> -llibshlwapi
    sed -i -e "s/[A-Z]:\/.\+\/lib\/libshlwapi\.a/-lshlwapi/g" ${INSTALL_DIR}/lib/pkgconfig/libplacebo.pc
    sed -i -e "s/[A-Z]:\/.\+\/lib\/libversion\.a/-lversion/g" ${INSTALL_DIR}/lib/pkgconfig/libplacebo.pc
fi

if should_build LIBPLACEBO_DLL; then
    cd $BUILD_DIR/$TARGET_ARCH
    if [ ! -d "libplacebo_dll" ]; then
        find "${SRC_DIR}" -type d -name "libplacebo*" | xargs -i cp -r {} ./libplacebo_dll
        start_build "libplacebo_dll"
        cd ./libplacebo_dll
        if [ "$MINGWDIR" != "" ]; then
            patch -p1 < $PATCHES_DIR/libplacebo_use_shaderc_combined.diff
            patch -p1 < $PATCHES_DIR/libplacebo_d3d11_build.diff
            patch -p1 < $PATCHES_DIR/libplacebo_win32_alloc_alignment.diff
        fi
        CC=gcc \
        CXX=g++ \
        PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
        CFLAGS="${BUILD_CCFLAGS}" \
        CPPFLAGS="${BUILD_CCFLAGS} -I${INSTALL_DIR}/include" \
        LDFLAGS="${BUILD_LDFLAGS} -L${INSTALL_DIR}/lib" \
        meson build --buildtype release --prefix=$INSTALL_DIR -Dd3d11=enabled -Ddefault_library=shared -Dprefer_static=false -Dstrip=true -Ddemos=false -Dtests=false
        sed -i 's/libstdc++.dll.a/libstdc++.a/g' build/build.ninja
        ninja -C build

        #dllからlib,defファイルを作成
        cd build/src
        LIBPLACEBO_DLL_FILENAME=$(basename `find ./libplacebo-*.dll`)
        LIBPLACEBO_DLL_FILENAME_WITHOUT_EXT=${LIBPLACEBO_DLL_FILENAME/.dll/}
        LIBPLACEBO_DEF_FILENAME=${LIBPLACEBO_DLL_FILENAME}.def
        LIBPLACEBO_DEF_FILENAME=${LIBPLACEBO_DEF_FILENAME/.dll.def/.def}
        echo ${LIBPLACEBO_DLL_FILENAME_WITHOUT_EXT}
        echo "dumpbin.exe /exports ${LIBPLACEBO_DLL_FILENAME} > ${LIBPLACEBO_DEF_FILENAME}.tmp" > dumpbin.bat
        eval "./dumpbin.bat"
        echo "LIBRARY ${LIBPLACEBO_DLL_FILENAME_WITHOUT_EXT}" > ${LIBPLACEBO_DEF_FILENAME}
        echo "EXPORTS" >> ${LIBPLACEBO_DEF_FILENAME}
        sed -n '/ordinal hint/,/Summary/p' ${LIBPLACEBO_DEF_FILENAME}.tmp | sed '/ordinal hint\|^$\|Summary/d' | awk '{print " "$4}' >> ${LIBPLACEBO_DEF_FILENAME}
        LIBPLACEBO_LIB_FILENAME=$(basename $LIBPLACEBO_DEF_FILENAME .def).lib
        lib.exe -machine:$TARGET_ARCH -def:$LIBPLACEBO_DEF_FILENAME -out:$LIBPLACEBO_LIB_FILENAME
        #cp `find ./.libs/libass-*.dll` .
    fi
fi

cd $BUILD_DIR/$TARGET_ARCH
if should_build ZIMG && [ ! -d "zimg" ]; then
    find "${SRC_DIR}" -type d -name "zimg*" | xargs -i cp -r {} ./zimg
    start_build "zimg"
    cd zimg
    ./autogen.sh
    
    CFLAGS="${BUILD_CCFLAGS}" \
    CXXFLAGS="${BUILD_CCFLAGS}" \
    LDFLAGS="${BUILD_LDFLAGS}" \
        ./configure \
        --prefix=$INSTALL_DIR \
        --disable-shared \
        --enable-static
    make -j$NJOBS && make install
fi

if should_build X264; then
    cd $BUILD_DIR/$TARGET_ARCH
    if [ ! -d "x264" ]; then
        if [ "${ENABLE_PGO}" = "TRUE" ]; then
            ensure_test_yuv_files
        fi
        find "${SRC_DIR}" -type d -name "x264*" | xargs -i cp -r {} ./x264
        start_build "x264"
        cd x264
        X264_ENABLE_LTO=
        if [ $ENABLE_LTO = "TRUE" ]; then
            X264_ENABLE_LTO=--enable-lto
        fi
        patch < ${PATCHES_DIR}/x264_makefile.diff
        PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
        ./configure \
         --prefix=$INSTALL_DIR \
         --enable-strip \
         --disable-ffms \
         --disable-gpac \
         --disable-lavf \
         --enable-static \
         --disable-shared \
         $X264_ENABLE_LTO \
         --bit-depth=all \
         --extra-cflags="${BUILD_CCFLAGS}" \
         --extra-ldflags="${BUILD_LDFLAGS}"
        if [ "${ENABLE_PGO}" = "TRUE" ]; then
            make fprofiled VIDS="${YUVFILE}" -j$NJOBS && make install
        else
            make -j$NJOBS && make install
        fi
    fi
fi

if should_build X265; then
    cd $BUILD_DIR/$TARGET_ARCH
    if [ ! -d "x265" ]; then
        ensure_test_yuv_files
        find "${SRC_DIR}" -type d -name "x265*" | xargs -i cp -r {} ./x265
        start_build "x265"
        cd x265
        # shallow clone では tag 祖先が無く Version.cmake が空タグで失敗するため、
        # タグ解決できない場合は x265Version.txt 経路を使う
        if [ -f x265Version.txt ] && ! git describe --abbrev=0 --tags >/dev/null 2>&1; then
            rm -rf .git
        fi
        patch -p 1 < ${PATCHES_DIR}/x265_version.diff
        patch -p 1 < ${PATCHES_DIR}/x265_zone_param.diff
        patch -p 0 < ${PATCHES_DIR}/x265_json11.diff
        mkdir build/msys2 && cd build/msys2
        mkdir 8bit
        mkdir 12bit && cd 12bit
        cmake -G "${CMAKE_GENERATOR}" ../../../source \
            -DHIGH_BIT_DEPTH=ON \
            -DEXPORT_C_API=OFF \
            -DENABLE_SHARED=OFF \
            -DENABLE_ALPHA=ON \
            -DENABLE_MULTIVIEW=ON \
            -DENABLE_SCC_EXT=ON \
            -DENABLE_HDR10_PLUS=OFF \
            -DENABLE_CLI=OFF \
            -DMAIN12=ON \
            -DCMAKE_C_FLAGS="${BUILD_CCFLAGS} ${PROFILE_GEN_CC}" \
            -DCMAKE_CXX_FLAGS="${BUILD_CCFLAGS} ${PROFILE_GEN_CC}" \
            -DCMAKE_EXE_LINKER_FLAGS="${BUILD_LDFLAGS}"
        make -j${NJOBS} &
        
        cd ../
        mkdir 10bit && cd 10bit
        cmake -G "${CMAKE_GENERATOR}" ../../../source \
            -DHIGH_BIT_DEPTH=ON \
            -DEXPORT_C_API=OFF \
            -DENABLE_SHARED=OFF \
            -DENABLE_ALPHA=ON \
            -DENABLE_MULTIVIEW=ON \
            -DENABLE_SCC_EXT=ON \
            -DENABLE_HDR10_PLUS=ON \
            -DENABLE_CLI=OFF \
            -DCMAKE_C_FLAGS="${BUILD_CCFLAGS} ${PROFILE_GEN_CC}" \
            -DCMAKE_CXX_FLAGS="${BUILD_CCFLAGS} ${PROFILE_GEN_CC}" \
            -DCMAKE_EXE_LINKER_FLAGS="${BUILD_LDFLAGS} ${PROFILE_GEN_LD}"
        make -j${NJOBS} &

        cd ../8bit
        wait
        cp ../10bit/libx265.a libx265_main10.a
        cp ../12bit/libx265.a libx265_main12.a
        X265_EXTRA_LIB="x265_main10;x265_main12"
        cmake -G "${CMAKE_GENERATOR}" ../../../source \
            -DEXTRA_LIB="${X265_EXTRA_LIB}" \
            -DEXTRA_LINK_FLAGS=-L. \
            -DLINKED_10BIT=ON \
            -DLINKED_12BIT=ON \
            -DENABLE_SHARED=OFF \
            -DENABLE_ALPHA=ON \
            -DENABLE_MULTIVIEW=ON \
            -DENABLE_SCC_EXT=ON \
            -DENABLE_HDR10_PLUS=OFF \
            -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR \
            -DCMAKE_C_FLAGS="${BUILD_CCFLAGS} ${PROFILE_GEN_CC}" \
            -DCMAKE_CXX_FLAGS="${BUILD_CCFLAGS} ${PROFILE_GEN_CC}" \
            -DCMAKE_EXE_LINKER_FLAGS="${BUILD_LDFLAGS} ${PROFILE_GEN_LD}"
        make -j${NJOBS}

        #profileのための実行はシングルスレッドで行う
        # 新しいx265は raw YUV で --fps 指定が必須
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --fps 30 -o /dev/null --input "${YUVFILE}" --preset faster
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --fps 30 -o /dev/null --input "${YUVFILE}" --preset fast
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --fps 30 -o /dev/null --input "${YUVFILE}"
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --fps 30 -o /dev/null --input "${YUVFILE}" --preset slow
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --fps 30 -o /dev/null --input "${YUVFILE}" --preset slower
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --input-depth 10 --fps 30 -o /dev/null --input "${YUVFILE_10}" --output-depth 10 --preset faster
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --input-depth 10 --fps 30 -o /dev/null --input "${YUVFILE_10}" --output-depth 10 --preset fast
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --input-depth 10 --fps 30 -o /dev/null --input "${YUVFILE_10}" --output-depth 10
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --input-depth 10 --fps 30 -o /dev/null --input "${YUVFILE_10}" --output-depth 10 --preset slow
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --input-depth 10 --fps 30 -o /dev/null --input "${YUVFILE_10}" --output-depth 10 --preset slower
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --input-depth 10 --fps 30 -o /dev/null --input "${YUVFILE_10}" --output-depth 12 --preset faster
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --input-depth 10 --fps 30 -o /dev/null --input "${YUVFILE_10}" --output-depth 12 --preset fast
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --input-depth 10 --fps 30 -o /dev/null --input "${YUVFILE_10}" --output-depth 12
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --input-depth 10 --fps 30 -o /dev/null --input "${YUVFILE_10}" --output-depth 12 --preset slow
        ./x265 --pools none --frame-threads 1 --lookahead-slices 0 --input-res 1280x720 --input-depth 10 --fps 30 -o /dev/null --input "${YUVFILE_10}" --output-depth 12 --preset slower
        
        cd ../12bit
        cmake -G "${CMAKE_GENERATOR}" ../../../source \
            -DHIGH_BIT_DEPTH=ON \
            -DEXPORT_C_API=OFF \
            -DENABLE_SHARED=OFF \
            -DENABLE_ALPHA=ON \
            -DENABLE_MULTIVIEW=ON \
            -DENABLE_SCC_EXT=ON \
            -DENABLE_HDR10_PLUS=OFF \
            -DSTATIC_LINK_CRT=ON \
            -DENABLE_CLI=OFF \
            -DMAIN12=ON \
            -DCMAKE_C_FLAGS="${BUILD_CCFLAGS} ${PROFILE_USE_CC}" \
            -DCMAKE_CXX_FLAGS="${BUILD_CCFLAGS} ${PROFILE_USE_CC}" \
            -DCMAKE_EXE_LINKER_FLAGS="${BUILD_LDFLAGS}"
        make -j${NJOBS} &
        
        cd ../10bit
        cmake -G "${CMAKE_GENERATOR}" ../../../source \
            -DHIGH_BIT_DEPTH=ON \
            -DEXPORT_C_API=OFF \
            -DENABLE_SHARED=OFF \
            -DENABLE_ALPHA=ON \
            -DENABLE_MULTIVIEW=ON \
            -DENABLE_SCC_EXT=ON \
            -DENABLE_HDR10_PLUS=ON \
            -DSTATIC_LINK_CRT=ON \
            -DENABLE_CLI=OFF \
            -DCMAKE_C_FLAGS="${BUILD_CCFLAGS} ${PROFILE_USE_CC}" \
            -DCMAKE_CXX_FLAGS="${BUILD_CCFLAGS} ${PROFILE_USE_CC}" \
            -DCMAKE_EXE_LINKER_FLAGS="${BUILD_LDFLAGS} ${PROFILE_GEN_LD}"
        make -j${NJOBS} &

        cd ../8bit
        wait
        cp ../10bit/libx265.a libx265_main10.a
        cp ../12bit/libx265.a libx265_main12.a
        X265_EXTRA_LIB="x265_main10;x265_main12"
        cmake -G "${CMAKE_GENERATOR}" ../../../source \
            -DEXTRA_LIB="${X265_EXTRA_LIB}" \
            -DEXTRA_LINK_FLAGS=-L. \
            -DLINKED_10BIT=ON \
            -DLINKED_12BIT=ON \
            -DSTATIC_LINK_CRT=ON \
            -DENABLE_SHARED=OFF \
            -DENABLE_ALPHA=ON \
            -DENABLE_MULTIVIEW=ON \
            -DENABLE_SCC_EXT=ON \
            -DENABLE_HDR10_PLUS=OFF \
            -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR \
            -D CMAKE_INSTALL_LIBDIR=lib \
            -DCMAKE_C_FLAGS="${BUILD_CCFLAGS} ${PROFILE_USE_CC}" \
            -DCMAKE_CXX_FLAGS="${BUILD_CCFLAGS} ${PROFILE_USE_CC}" \
            -DCMAKE_EXE_LINKER_FLAGS="${BUILD_LDFLAGS} ${PROFILE_USE_LD}"
        make -j${NJOBS}

        mv libx265.a libx265_main.a
        echo -n -e "create libx265.a\naddlib libx265_main.a\naddlib libx265_main10.a\naddlib libx265_main12.a\nsave\nend" | ar -M
        make install
        # static linkがうまくいくように書き換え（-lstdc++ は DLL が選ばれる）
        sed -i -e "s/^Libs.private:.*/Libs.private: ${LIBSTDCXX_STATIC_FLAGS}/g" $INSTALL_DIR/lib/pkgconfig/x265.pc
    fi
fi

install_xvidcore_lib() {
    local built=""
    # MinGW の platform.inc は静的ライブラリ名を xvidcore.a にする。
    # Unix 向けの libxvidcore.a も残っている場合はそちらを使う。
    if [ -f '=build/libxvidcore.a' ]; then
        built='=build/libxvidcore.a'
    elif [ -f '=build/xvidcore.a' ]; then
        built='=build/xvidcore.a'
    else
        echo "xvidcore static library was not built"
        exit 1
    fi
    mkdir -p "$INSTALL_DIR/include" "$INSTALL_DIR/lib"
    cp ../../src/xvid.h "$INSTALL_DIR/include/"
    cp "$built" "$INSTALL_DIR/lib/libxvidcore.a"
}

if should_build XVIDCORE; then
    cd $BUILD_DIR/$TARGET_ARCH
    if [ ! -d "xvidcore" ] || [ ! -f "$INSTALL_DIR/lib/libxvidcore.a" ]; then
        if [ ! -d "xvidcore" ]; then
            find "${SRC_DIR}" -type d -name "xvidcore*" | xargs -i cp -r {} ./xvidcore
        fi
        cd xvidcore/build/generic
        if [ ! -f '=build/libxvidcore.a' ] && [ ! -f '=build/xvidcore.a' ]; then
            start_build "xvidcore"
            ./configure --help
            ./bootstrap.sh
            CFLAGS="${BUILD_CCFLAGS} -std=gnu17" \
            CPPFLAGS=${BUILD_CCFLAGS} \
            LDFLAGS=${BUILD_LDFLAGS} \
            ./configure --prefix=$INSTALL_DIR
            make -j${NJOBS}
        fi
        install_xvidcore_lib
    fi
fi

if should_build VVENC; then
    cd $BUILD_DIR/$TARGET_ARCH
    if [ ! -d "vvenc" ]; then
        find "${SRC_DIR}" -type d -name "vvenc*" | xargs -i cp -r {} ./vvenc
        start_build "vvenc"
        cd vvenc
        VVENC_LTO=
        if [ $ENABLE_LTO != "TRUE" ]; then
            # vvencは自動でltoが強制されるが、これを無効化する
            # そうしないとlink時にエラーになることがある
            # どうしてパッと切れない…ここまでやらないといけないのはどうなんだ…
            for f in CMakeLists.txt; do
              cp -a "$f" "$f.bak"

              # 1) IPO/LTO を Release系でOFF
              sed -i -E \
                's/(CMAKE_INTERPROCEDURAL_OPTIMIZATION_(RELEASE|RELWITHDEBINFO|MINSIZEREL))[[:space:]]+ON/\1 OFF/g' \
                "$f"

              # 2) -flto=auto を入れる add_link_options をコメントアウト
              sed -i -E \
                '/add_link_options\(.*-flto/ s/^/# DISABLE_LTO: /' \
                "$f"
            done
            VVENC_LTO="-fno-lto"
        fi
        mkdir build && cd build
        CC=gcc \
        CXX=g++ \
        PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
        CFLAGS="${BUILD_CCFLAGS} ${VVENC_LTO}" \
        CPPFLAGS="${BUILD_CCFLAGS} ${VVENC_LTO}" \
        LDFLAGS="${BUILD_LDFLAGS} ${VVENC_LTO}" \
        cmake -G "${CMAKE_GENERATOR}" \
            -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR \
            -DCMAKE_INSTALL_LIBDIR=lib \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_C_FLAGS="${BUILD_CCFLAGS} ${VVENC_LTO}" \
            -DCMAKE_CXX_FLAGS="${BUILD_CCFLAGS} ${VVENC_LTO}" \
            -DCMAKE_EXE_LINKER_FLAGS="${BUILD_LDFLAGS} ${VVENC_LTO}" \
            -DCMAKE_SHARED_LINKER_FLAGS="${BUILD_LDFLAGS} ${VVENC_LTO}" \
            -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF \
            -DVVENC_INSTALL_FULLFEATURE_APP=OFF \
            -DVVENC_ENABLE_THIRDPARTY_JSON=OFF \
            -DVVENC_LIBRARY_ONLY=ON \
            -DVVENC_ENABLE_WERROR=OFF \
            -DBUILD_TESTING=OFF \
            ..
        make -j${NJOBS} && make install
        VVENC_PC_FILE="$INSTALL_DIR/lib/pkgconfig/libvvenc.pc"
        if [ ! -f "$VVENC_PC_FILE" ] && [ -f "$INSTALL_DIR/lib/pkgconfig/vvenc.pc" ]; then
            VVENC_PC_FILE="$INSTALL_DIR/lib/pkgconfig/vvenc.pc"
        fi
        if [ ! -f "$VVENC_PC_FILE" ]; then
            echo "vvenc pkg-config file not found."
            exit 1
        fi
        # static linkがうまくいくように書き換え
        # -lstdc++ は MinGW で DLL が選ばれ、Libs.private の -l:libstdc++.a と二重リンクになる
        if [ "$MINGWDIR" = "" ] && [ -f "$LIBSTDCXX_A" ]; then
            sed -i -e "s#^Libs:.*#Libs: -L\${libdir} -lvvenc ${LIBSTDCXX_STATIC_FLAGS}#g" "$VVENC_PC_FILE"
            sed -i -e 's#^Libs.private:.*#Libs.private: -lm -lgcc -lgcc#g' "$VVENC_PC_FILE"
        else
            sed -i -e "s#^Libs:.*#Libs: -L\${libdir} -lvvenc ${LIBSTDCXX_STATIC_FLAGS}#g" "$VVENC_PC_FILE"
        fi
        normalize_static_libstdcxx_pc_dir "$(dirname "$VVENC_PC_FILE")"
    fi
fi

if should_build SVT_AV1; then
    cd $BUILD_DIR/$TARGET_ARCH
    if [ ! -d "svt-av1" ]; then
        start_build "svt-av1"
        ensure_test_yuv_files
        find "${SRC_DIR}" -type d -name "svt-av1*" | xargs -i cp -r {} ./svt-av1
        cd svt-av1
        mkdir -p build/msys2 && cd build/msys2
        SVTAV1_ENABLE_LTO=OFF
        if [ $ENABLE_LTO = "TRUE" ]; then
            SVTAV1_ENABLE_LTO=ON
        fi
        SVTAV1_ARCH_OPTIONS="-DENABLE_NASM=OFF -DENABLE_AVX512=OFF"
        if [ "$TARGET_ARCH" = "x86" ] || [ "$TARGET_ARCH" = "x64" ]; then
            SVTAV1_ARCH_OPTIONS="-DENABLE_NASM=ON -DENABLE_AVX512=ON -DCMAKE_ASM_NASM_COMPILER=nasm"
        fi
        if [ "${ENABLE_PGO}" = "TRUE" ]; then
            cmake -G "${CMAKE_GENERATOR}" \
                -DCMAKE_BUILD_TYPE=Release \
                -DBUILD_SHARED_LIBS=OFF \
                -DBUILD_TESTING=OFF \
                -DNATIVE=OFF \
                -DSVT_AV1_LTO=$SVTAV1_ENABLE_LTO \
                ${SVTAV1_ARCH_OPTIONS} \
                -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR \
                -DCMAKE_INSTALL_LIBDIR=lib \
                -DCMAKE_C_FLAGS="${BUILD_CCFLAGS} ${PROFILE_GEN_CC} ${PROFILE_SVTAV1}" \
                -DCMAKE_CXX_FLAGS="${BUILD_CCFLAGS} ${PROFILE_GEN_CC} ${PROFILE_SVTAV1}" \
                -DCMAKE_EXE_LINKER_FLAGS="${BUILD_LDFLAGS} ${PROFILE_GEN_LD} ${PROFILE_SVTAV1}" \
                ../..
            make -j${NJOBS}

            SVTAV1_ENC_APP="../../Bin/Release/SvtAv1EncApp"
            if [ -x "${SVTAV1_ENC_APP}.exe" ]; then
                SVTAV1_ENC_APP="${SVTAV1_ENC_APP}.exe"
            fi
            if [ ! -x "${SVTAV1_ENC_APP}" ]; then
                echo "SvtAv1EncApp not found: ${SVTAV1_ENC_APP}"
                exit 1
            fi

            if [ "$TARGET_ARCH" = "x86" ] || [ "$TARGET_ARCH" = "x64" ]; then
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE}    --preset 4 -n 30 --asm avx512
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE}    --preset 8 -n 30 --asm avx512
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE}    --preset 4 -n 30 --asm avx2
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE}    --preset 8 -n 30 --asm avx2
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE_10} --preset 4 -n 30 --input-depth 10 --asm avx512
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE_10} --preset 8 -n 30 --input-depth 10 --asm avx512
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE_10} --preset 4 -n 30 --input-depth 10 --asm avx2
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE_10} --preset 8 -n 30 --input-depth 10 --asm avx2
            else
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE}    --preset 4 -n 30
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE}    --preset 8 -n 30
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE_10} --preset 4 -n 30 --input-depth 10
                "${SVTAV1_ENC_APP}" -w 1280 -h 720 --crf 30 --scd 1 --fps-num 30 --fps-denom 1 -b /dev/null -i ${YUVFILE_10} --preset 8 -n 30 --input-depth 10
            fi

            cmake -G "${CMAKE_GENERATOR}" \
                -DCMAKE_BUILD_TYPE=Release \
                -DBUILD_SHARED_LIBS=OFF \
                -DBUILD_TESTING=OFF \
                -DNATIVE=OFF \
                -DSVT_AV1_LTO=$SVTAV1_ENABLE_LTO \
                ${SVTAV1_ARCH_OPTIONS} \
                -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR \
                -DCMAKE_INSTALL_LIBDIR=lib \
                -DCMAKE_C_FLAGS="${BUILD_CCFLAGS} ${PROFILE_USE_CC} ${PROFILE_SVTAV1}" \
                -DCMAKE_CXX_FLAGS="${BUILD_CCFLAGS} ${PROFILE_USE_CC} ${PROFILE_SVTAV1}" \
                -DCMAKE_EXE_LINKER_FLAGS="${BUILD_LDFLAGS} ${PROFILE_USE_LD} ${PROFILE_SVTAV1}" \
                ../..
            make -j${NJOBS} && make install
        else
            cmake -G "${CMAKE_GENERATOR}" \
                -DCMAKE_BUILD_TYPE=Release \
                -DBUILD_SHARED_LIBS=OFF \
                -DBUILD_TESTING=OFF \
                -DNATIVE=OFF \
                -DSVT_AV1_LTO=$SVTAV1_ENABLE_LTO \
                ${SVTAV1_ARCH_OPTIONS} \
                -DCMAKE_INSTALL_PREFIX=$INSTALL_DIR \
                -DCMAKE_INSTALL_LIBDIR=lib \
                -DCMAKE_C_FLAGS="${BUILD_CCFLAGS}" \
                -DCMAKE_CXX_FLAGS="${BUILD_CCFLAGS}" \
                -DCMAKE_EXE_LINKER_FLAGS="${BUILD_LDFLAGS}" \
                ../..
            make -j${NJOBS} && make install
        fi
    fi
fi

# exe向けlibvmaf。実装は build_libvmaf.sh に委譲する。
if should_build LIBVMAF; then
    cd "$BUILD_DIR/$TARGET_ARCH"
    VMAF_EXPECT_CUDA="FALSE"
    if [ "$TARGET_ARCH" = "x64" ] && [ "$DISABLE_CUDA" != "TRUE" ]; then
        VMAF_EXPECT_CUDA="TRUE"
    fi
    VMAF_CUDA_CONFIG="${BUILD_DIR}/${TARGET_ARCH}/vmaf/libvmaf/build/src/config.h"
    VMAF_BUILT_WITH_CUDA="FALSE"
    if grep -q 'HAVE_CUDA 1' "$VMAF_CUDA_CONFIG" 2>/dev/null; then
        VMAF_BUILT_WITH_CUDA="TRUE"
    fi
    if [ ! -d "vmaf" ] || [ ! -f "${INSTALL_DIR}/lib/pkgconfig/libvmaf.pc" ] || [ "$VMAF_EXPECT_CUDA" != "$VMAF_BUILT_WITH_CUDA" ]; then
        start_build "libvmaf"
        if [ ! -f "${SCRIPT_DIR}/build_libvmaf.sh" ]; then
            echo "build_libvmaf.sh not found: ${SCRIPT_DIR}/build_libvmaf.sh"
            exit 1
        fi
        LIBVMAF_ARGS=(--skip-src-archive)
        if [ "$VMAF_EXPECT_CUDA" = "TRUE" ]; then
            LIBVMAF_ARGS+=(--enable-cuda)
        else
            LIBVMAF_ARGS+=(--disable-cuda)
        fi
        # BUILD_DIR/SRC_DIR を共有し、exe/x64/build へインストールさせる
        VMAF_VERSION="${VER_VMAF}" BUILD_DIR="$BUILD_DIR" SRC_DIR="$SRC_DIR" \
            bash "${SCRIPT_DIR}/build_libvmaf.sh" "${LIBVMAF_ARGS[@]}"
        if [ ! -f "${INSTALL_DIR}/lib/pkgconfig/libvmaf.pc" ]; then
            echo "libvmaf.pc was not installed: ${INSTALL_DIR}/lib/pkgconfig/libvmaf.pc"
            exit 1
        fi
        if [ "$VMAF_EXPECT_CUDA" = "TRUE" ]; then
            if [ ! -f "${INSTALL_DIR}/include/libvmaf/libvmaf_cuda.h" ]; then
                echo "CUDA-enabled libvmaf headers missing: ${INSTALL_DIR}/include/libvmaf/libvmaf_cuda.h"
                exit 1
            fi
            if ! grep -q 'HAVE_CUDA 1' "$VMAF_CUDA_CONFIG" 2>/dev/null; then
                echo "libvmaf was built without HAVE_CUDA."
                exit 1
            fi
        fi
        normalize_static_libstdcxx_pc_dir "${INSTALL_DIR}/lib/pkgconfig"
    fi
fi

# cd $BUILD_DIR/$TARGET_ARCH
# if [ ! -d "gmp" ]; then
    # find ../src/ -type d -name "gmp-*" | xargs -i cp -r {} ./gmp
    # start_build "gmp"
    # cd ./gmp
    # PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    # CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    # CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    # LDFLAGS="${BUILD_LDFLAGS}" \
     # ./configure \
     # --prefix=$INSTALL_DIR \
     # --disable-shared \
     # --enable-static
     # make install -j$NJOBS
 # fi

# cd $BUILD_DIR/$TARGET_ARCH
# if [ ! -d "nettle" ]; then
    # find ../src/ -type d -name "nettle-*" | xargs -i cp -r {} ./nettle
    # start_build "nettle"
    # cd ./nettle
    # PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
    # CFLAGS="${BUILD_CCFLAGS_SMALL}" \
    # CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
    # LDFLAGS="${BUILD_LDFLAGS}" \
     # ./configure \
     # --prefix=$INSTALL_DIR \
     # --disable-shared \
     # --enable-static --disable-openssl
    # make install -j$NJOBS
# fi

# cd $BUILD_DIR/$TARGET_ARCH/gnutls
# PKG_CONFIG_PATH=${INSTALL_DIR}/lib/pkgconfig \
# CFLAGS="${BUILD_CCFLAGS_SMALL}" \
# CPPFLAGS="${BUILD_CCFLAGS_SMALL}" \
# LDFLAGS="${BUILD_LDFLAGS}" \
# ./configure \
# --prefix=$INSTALL_DIR \
# --disable-shared --disable-cxx \
# --disable-openssl-compatibility \
# --disable-doc --disable-gtk-doc-html \
# --with-included-libtasn1 --without-p11-kit
# sed -i.orig -e "/Libs.private:/s/$/ -lcrypt32/" lib/gnutls.pc
# make install -j$NJOBS

if [ $ENABLE_SWSCALE = "TRUE" ]; then
    SWSCALE_ARG="--enable-swscale"
else
    SWSCALE_ARG="--disable-swscale"
fi

if [ $FOR_FFMPEG4 = "TRUE" ]; then
    PKG_CONFIG_FLAGS=""
    FFMPEG5_CUDA_DISABLE_FLAGS=""
else
    PKG_CONFIG_FLAGS="--pkg-config-flags=\"--static\""
    FFMPEG5_CUDA_DISABLE_FLAGS=" --disable-cuda-nvcc --disable-cuda-llvm"
fi

# --target exe (x64) + --enable-nonfree: nvcc で scale_cuda 等を有効化する。
# DLL/audenc、および nonfree なしでは CUDA カーネルコンパイルは無効。
FFMPEG_CUDA_ENABLE_FLAGS=""
if [ "$BUILD_EXE" = "TRUE" ] && [ "$FOR_AUDENC" != "TRUE" ] && [ "$TARGET_ARCH" = "x64" ] && [ "$ENABLE_NONFREE" = "TRUE" ] && [ "$DISABLE_CUDA" != "TRUE" ]; then
    if find_ffmpeg_cuda_path; then
        export CUDA_PATH
        export PATH="${CUDA_PATH}/bin:${PATH}"
    fi
    if find_ffmpeg_cuda_nvcc; then
        FFMPEG5_CUDA_DISABLE_FLAGS=""
        FFMPEG_CUDA_ENABLE_FLAGS="--enable-cuda-nvcc --disable-cuda-llvm --nvcc=${FFMPEG_CUDA_NVCC}"
        # CUDA 11.8 + 新しい MSVC ではホストコンパイラ検査で落ちる。
        # libvmaf と同じ NVCC_PREPEND_FLAGS を configure/make に渡す。
        export NVCC_PREPEND_FLAGS="${NVCC_PREPEND_FLAGS:--allow-unsupported-compiler -D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH}"
        echo "FFmpeg CUDA filters: enabled (nvcc=${FFMPEG_CUDA_NVCC}, CUDA_PATH=${CUDA_PATH:-})"
        echo "NVCC_PREPEND_FLAGS=${NVCC_PREPEND_FLAGS}"
    fi
    if [ -z "$FFMPEG_CUDA_ENABLE_FLAGS" ]; then
        echo "FFmpeg CUDA filters with --enable-nonfree require CUDA Toolkit (nvcc) for --target exe on x64."
        echo "Set CUDA_PATH or install CUDA Toolkit."
        exit 1
    fi
fi

FFMPEG_X86_DISABLE_FLAGS=""
if [ "$TARGET_ARCH" = "x86" ] || [ "$TARGET_ARCH" = "x64" ]; then
    FFMPEG_X86_DISABLE_FLAGS="--disable-amd3dnow --disable-amd3dnowext --disable-xop --disable-fma4 --disable-aesni"
fi

if [ $TARGET_ARCH != "x86" ]; then
    ENCODER_LIBS=""
    if [ "${BUILD_LIB_VVENC}" = "TRUE" ]; then
        ENCODER_LIBS="${ENCODER_LIBS} --enable-libvvenc"
    fi
    if [ "${BUILD_LIB_SVT_AV1}" = "TRUE" ]; then
        ENCODER_LIBS="${ENCODER_LIBS} --enable-libsvtav1"
    fi
else
    ENCODER_LIBS=""
fi

if [ $ENABLE_GPL = "TRUE" ]; then
  GPL_LIBS="--enable-gpl --enable-libx264 --enable-libx265 --enable-libxvid"
else
  GPL_LIBS=""
fi

NONFREE_LIBS=""
if [ "$ENABLE_NONFREE" = "TRUE" ]; then
  NONFREE_LIBS="--enable-nonfree"
fi

ARIB_LIBS=""
if [ "${BUILD_LIB_LIBARIBCAPTION}" = "TRUE" ]; then
    ARIB_LIBS="${ARIB_LIBS} --enable-libaribcaption"
fi
if [ "${BUILD_LIB_ARIBB24}" = "TRUE" ]; then
    ARIB_LIBS="${ARIB_LIBS} --enable-libaribb24"
fi

SOXR_LIBS=""
if [ "${BUILD_LIB_SOXR}" = "TRUE" ]; then
    SOXR_LIBS="--enable-libsoxr"
fi

LIBBLURAY_LIBS=""
if [ "${BUILD_LIB_LIBBLURAY}" = "TRUE" ]; then
    LIBBLURAY_LIBS="--enable-libbluray"
fi

# Linux静的リンク時、libsoxr等が要求するlibmを明示的に末尾へ渡す
FFMPEG_EXTRA_LIBS=""
if [ "$MINGWDIR" = "" ]; then
    FFMPEG_EXTRA_LIBS="--extra-libs=-lm --extra-libs=${LIBSTDCXX_STATIC_FLAGS}"
    if [ -n "${LIBVA_BUILD_PREFIX:-}" ]; then
        FFMPEG_EXTRA_LIBS="${FFMPEG_EXTRA_LIBS} --extra-libs=-ldl"
    fi
fi

TWOLAME_LIBS=""
if [ "${BUILD_LIB_TWOLAME}" = "TRUE" ]; then
    TWOLAME_LIBS="--enable-libtwolame"
fi

FFMPEG_LIBVPL_FLAGS=""
if [ "${BUILD_LIB_LIBVPL}" = "TRUE" ]; then
    FFMPEG_LIBVPL_FLAGS="--enable-libvpl"
fi

FFMPEG_NV_CODEC_FLAGS=""
if [ "${BUILD_LIB_NV_CODEC_HEADERS}" = "TRUE" ]; then
    FFMPEG_NV_CODEC_FLAGS="--enable-ffnvcodec --enable-nvdec --enable-cuvid"
fi

FFMPEG_LIBPLACEBO_FLAGS=""
if [ "${BUILD_LIB_LIBPLACEBO}" = "TRUE" ]; then
    FFMPEG_LIBPLACEBO_FLAGS="--enable-libplacebo"
fi

FFMPEG_GLSLANG_FLAGS=""
# FFmpeg 9 以降は --enable-libglslang が削除済み。
# glslang 自体は libplacebo/shaderc 依存としてビルドするが、configure には渡さない。
if [ "${BUILD_LIB_GLSLANG}" = "TRUE" ] && [ "$FOR_FFMPEG4" = "TRUE" ]; then
    FFMPEG_GLSLANG_FLAGS="--enable-libglslang"
fi

FFMPEG_LIBVORBIS_FLAGS=""
if [ "${BUILD_LIB_LIBVORBIS}" = "TRUE" ]; then
    FFMPEG_LIBVORBIS_FLAGS="--enable-libvorbis"
fi

FFMPEG_LIBSPEEX_FLAGS=""
if [ "${BUILD_LIB_SPEEX}" = "TRUE" ]; then
    FFMPEG_LIBSPEEX_FLAGS="--enable-libspeex"
fi

FFMPEG_LIBMP3LAME_FLAGS=""
if [ "${BUILD_LIB_LAME}" = "TRUE" ]; then
    FFMPEG_LIBMP3LAME_FLAGS="--enable-libmp3lame"
fi

FFMPEG_FONTCONFIG_FLAGS=""
if [ "${BUILD_LIB_FONTCONFIG}" = "TRUE" ]; then
    FFMPEG_FONTCONFIG_FLAGS="--enable-fontconfig"
fi

FFMPEG_LIBFRIBIDI_FLAGS=""
if [ "${BUILD_LIB_FRIBIDI}" = "TRUE" ]; then
    FFMPEG_LIBFRIBIDI_FLAGS="--enable-libfribidi"
fi

FFMPEG_LIBFREETYPE_FLAGS=""
if [ "${BUILD_LIB_FREETYPE}" = "TRUE" ]; then
    FFMPEG_LIBFREETYPE_FLAGS="--enable-libfreetype"
fi

FFMPEG_LIBOPUS_FLAGS=""
if [ "${BUILD_LIB_OPUS}" = "TRUE" ]; then
    FFMPEG_LIBOPUS_FLAGS="--enable-libopus"
fi

FFMPEG_LIBASS_FLAGS=""
if [ "${BUILD_LIB_LIBASS}" = "TRUE" ]; then
    FFMPEG_LIBASS_FLAGS="--enable-libass"
fi

FFMPEG_LIBDAV1D_FLAGS=""
if [ "${BUILD_LIB_DAV1D}" = "TRUE" ]; then
    FFMPEG_LIBDAV1D_FLAGS="--enable-libdav1d"
fi

FFMPEG_LIBVPX_FLAGS=""
if [ "${BUILD_LIB_LIBVPX}" = "TRUE" ]; then
    FFMPEG_LIBVPX_FLAGS="--enable-libvpx"
fi

FFMPEG_LIBZIMG_FLAGS=""
if [ "${BUILD_LIB_ZIMG}" = "TRUE" ]; then
    FFMPEG_LIBZIMG_FLAGS="--enable-libzimg"
fi

FFMPEG_LIBVMAF_FLAGS=""
if [ "${BUILD_LIB_LIBVMAF}" = "TRUE" ]; then
    FFMPEG_LIBVMAF_FLAGS="--enable-libvmaf"
fi

FFMPEG_TSREPLACE_FLAGS=""
if [ "$FOR_TSREPLACE" = "TRUE" ]; then
    FFMPEG_TSREPLACE_FLAGS="--disable-avdevice --disable-hwaccels --disable-encoders --disable-cuvid --disable-ffnvcodec --disable-libdrm --disable-nvenc --disable-v4l2-m2m --disable-vaapi --disable-vulkan"
fi

# Linuxではlibiconvが不要/存在しないため、過去ビルド由来の-likonv混入を除去
if [ "$MINGWDIR" = "" ]; then
    sed -i 's/ -liconv//g' ${INSTALL_DIR}/lib/pkgconfig/*.pc 2>/dev/null || true
fi
# 既存成果物を再利用する場合でも、libstdc++ を静的かつリンク順が崩れない
# -l:libstdc++.a 形式へ正規化する
normalize_static_libstdcxx_pc_dir "$INSTALL_DIR/lib/pkgconfig"
if [ "$MINGWDIR" != "" ]; then
    # MinGW: shared DLL でも libiconv/libwinpthread を静的リンクさせる
    normalize_mingw_static_iconv_pthread_pc_dir "$INSTALL_DIR/lib/pkgconfig"
fi

# FFmpeg configure用pkg-config探索パス
PKG_CONFIG_PATH_FFMPEG=${INSTALL_DIR}/lib/pkgconfig
if [ "$MINGWDIR" = "" ] && [ -n "${LIBVA_BUILD_PREFIX:-}" ]; then
    PKG_CONFIG_PATH_FFMPEG="${LIBVA_BUILD_PREFIX}/lib/pkgconfig:${PKG_CONFIG_PATH_FFMPEG}"
fi
if [ "$MINGWDIR" = "" ]; then
    for pcdir in "${INSTALL_DIR}"/lib/*-linux-gnu/pkgconfig; do
        if [ -d "$pcdir" ]; then
            PKG_CONFIG_PATH_FFMPEG="${pcdir}:${PKG_CONFIG_PATH_FFMPEG}"
        fi
    done
fi

# MinGW では w32threads を使い libwinpthread-1.dll 依存を避ける。
# 依存ライブラリ(libvpx/libvvenc等)が要求する pthread は静的 libwinpthread.a で解消する。
FFMPEG_THREAD_FLAGS="--enable-pthreads"
if [ "$MINGWDIR" != "" ]; then
    FFMPEG_THREAD_FLAGS="--enable-w32threads --disable-pthreads"
fi

cd "$FFMPEG_WORK_DIR"
if [ "$FOR_AMTK" = "TRUE" ]; then
start_build "FFmpeg for Amatsukaze"
# MinGW DLL。依存 (zlib/bz2/lzma/iconv/libgcc/libstdc++/winpthread) は静的リンクする。
FFMPEG_INSTALL_DIR=$RELEASE_DIR
FFMPEG_LIBRARY_TYPE_FLAGS="--enable-shared --disable-static"
FFMPEG_EXTRA_LDFLAGS="${BUILD_LDFLAGS} -L${INSTALL_DIR}/lib"
FFMPEG_EXTRA_LDFLAGS=$(printf '%s' " ${FFMPEG_EXTRA_LDFLAGS} " | sed -E 's/ -static / /g' | sed -E 's/^ +//;s/ +$//')
rm -rf "${FFMPEG_INSTALL_DIR}"
mkdir -p "${FFMPEG_INSTALL_DIR}"
if [ "${BUILD_LIB_NV_CODEC_HEADERS}" = "TRUE" ]; then
    # NV_ENC_PRESET_HQ_GUID は n12 ヘッダから消えているため nvenc は明示的に無効。
    AMTK_NV_FLAGS="--enable-ffnvcodec --enable-cuvid --enable-nvdec --disable-nvenc"
else
    AMTK_NV_FLAGS="--disable-ffnvcodec --disable-cuvid --disable-nvdec --disable-nvenc --disable-cuda"
fi
PKG_CONFIG_PATH=${PKG_CONFIG_PATH_FFMPEG} \
./configure \
--prefix=${FFMPEG_INSTALL_DIR} \
--arch="${FFMPEG_ARCH}" \
--target-os="${FFMPEG_TARGET_OS}" \
--enable-gpl \
--enable-version3 \
--disable-postproc \
--enable-zlib \
--enable-bzlib \
--enable-lzma \
--enable-iconv \
--enable-libmfx \
--enable-dxva2 \
--enable-gray \
--disable-xlib \
--disable-vaapi \
--disable-vdpau \
--disable-videotoolbox \
--disable-audiotoolbox \
--disable-appkit \
--disable-avfoundation \
--disable-coreimage \
--disable-amf \
--disable-crystalhd \
--disable-d3d11va \
--disable-v4l2-m2m \
--disable-sdl2 \
--disable-schannel \
--disable-libcurl \
--disable-securetransport \
--disable-alsa \
--disable-sndio \
--disable-libxcb \
--disable-libxcb-shm \
--disable-libxcb-xfixes \
--disable-libxcb-shape \
--disable-xvmc \
$AMTK_NV_FLAGS \
--disable-doc \
--disable-network \
--disable-devices \
--disable-debug \
$FFMPEG_LIBRARY_TYPE_FLAGS \
$FFMPEG_X86_DISABLE_FLAGS \
$FFMPEG_THREAD_FLAGS \
--pkg-config-flags=--static \
--extra-cflags="${BUILD_CCFLAGS} -std=gnu11 ${FFMPEG_ARCH_CFLAGS}" \
--extra-ldflags="${FFMPEG_EXTRA_LDFLAGS}"
elif [ $FOR_AUDENC = "TRUE" ]; then
start_build "FFmpeg for Audenc"
pwd
PKG_CONFIG_PATH=${PKG_CONFIG_PATH_FFMPEG} \
./configure \
--prefix=${FFMPEG_TMP_DIR} \
$PKG_CONFIG_FLAGS \
--arch="${FFMPEG_ARCH}" \
--target-os="${FFMPEG_TARGET_OS}" \
--enable-version3 \
--disable-doc \
$SWSCALE_ARG \
$FFMPEG_DISABLE_ASM \
$GPL_LIBS \
--disable-avdevice \
--disable-hwaccels \
--disable-devices \
--disable-debug \
--disable-shared \
--disable-dxva2 \
--disable-d3d11va \
$FFMPEG5_CUDA_DISABLE_FLAGS \
$FFMPEG_X86_DISABLE_FLAGS \
--disable-libcurl \
--disable-network \
--disable-bsfs \
--enable-swresample \
--disable-protocols \
--enable-protocol="file,pipe,fd" \
--disable-decoders \
--enable-decoder="pcm*,adpcm*" \
--disable-demuxers \
--enable-demuxer="wav" \
--disable-encoders \
--enable-encoder="aac,ac3*,alac,adpcm*,eac3,flac,libmp3lame,libopus,libspeex,libtwolame,libmp3lame,libvorbis,mp2*,opus,pcm*,truehd,vorbis,wma*" \
--enable-libvorbis \
--enable-libspeex \
--enable-libmp3lame \
$TWOLAME_LIBS \
$SOXR_LIBS \
--enable-libopus \
--disable-filters \
--enable-filter=$CONFIGURE_AUDFILTER_LIST \
--enable-small \
--disable-mediafoundation \
--pkg-config-flags="--static" \
--extra-cflags="${BUILD_CCFLAGS} -Os -I${INSTALL_DIR}/include ${FFMPEG_ARCH_CFLAGS}" \
--extra-ldflags="${BUILD_LDFLAGS} -L${INSTALL_DIR}/lib" \
$FFMPEG_EXTRA_LIBS
elif [ $BUILD_EXE = "TRUE" ]; then
start_build "FFmpeg for Executable"
PKG_CONFIG_PATH=${PKG_CONFIG_PATH_FFMPEG} \
./configure \
--prefix=${FFMPEG_TMP_DIR} \
$PKG_CONFIG_FLAGS \
--arch="${FFMPEG_ARCH}" \
--target-os="${FFMPEG_TARGET_OS}" \
--enable-version3 \
--disable-debug \
--disable-shared \
--disable-doc \
--disable-libcurl \
$SWSCALE_ARG \
$FFMPEG_DISABLE_ASM \
$ENCODER_LIBS \
$GPL_LIBS \
$NONFREE_LIBS \
--disable-outdevs \
$FFMPEG_X86_DISABLE_FLAGS \
$FFMPEG_THREAD_FLAGS \
$FFMPEG5_CUDA_DISABLE_FLAGS \
$FFMPEG_CUDA_ENABLE_FLAGS \
--enable-bsfs \
--enable-filters \
--enable-swresample \
--disable-decoder=vorbis \
$FFMPEG_LIBVORBIS_FLAGS \
$FFMPEG_LIBSPEEX_FLAGS \
$FFMPEG_LIBMP3LAME_FLAGS \
$TWOLAME_LIBS \
$FFMPEG_FONTCONFIG_FLAGS \
$FFMPEG_LIBFRIBIDI_FLAGS \
$FFMPEG_LIBFREETYPE_FLAGS \
$SOXR_LIBS \
$FFMPEG_LIBOPUS_FLAGS \
$FFMPEG_LIBASS_FLAGS \
$FFMPEG_LIBDAV1D_FLAGS \
${FFMPEG_LIBVPL_FLAGS} \
$FFMPEG_LIBVPX_FLAGS \
${FFMPEG_GLSLANG_FLAGS} \
$FFMPEG_LIBZIMG_FLAGS \
$FFMPEG_LIBVMAF_FLAGS \
${FFMPEG_LIBPLACEBO_FLAGS} \
${FFMPEG_NV_CODEC_FLAGS} \
--disable-mediafoundation \
--pkg-config-flags="--static" \
$ARIB_LIBS \
--extra-cflags="${BUILD_CCFLAGS} -I${INSTALL_DIR}/include ${FFMPEG_ARCH_CFLAGS}" \
--extra-ldflags="${BUILD_LDFLAGS} -L${INSTALL_DIR}/lib" \
$FFMPEG_EXTRA_LIBS
else
if [ "$FOR_TSREPLACE" = "TRUE" ]; then
    start_build "FFmpeg for TSReplace Library"
else
    start_build "FFmpeg for Library"
fi
# Linux: 従来どおり INSTALL_DIR へ静的ライブラリを install
# MinGW: RELEASE_DIR へ共有 DLL を install
FFMPEG_INSTALL_DIR=$INSTALL_DIR
FFMPEG_LIBRARY_TYPE_FLAGS="--enable-static --disable-shared"
FFMPEG_EXTRA_LDFLAGS="${BUILD_LDFLAGS} -L${INSTALL_DIR}/lib"
if [ "$MINGWDIR" != "" ]; then
    FFMPEG_INSTALL_DIR=$RELEASE_DIR
    FFMPEG_LIBRARY_TYPE_FLAGS="--enable-shared --disable-static"
    # DLL 生成時は完全静的リンク (-static) を外す（-static-libgcc/-static-libstdc++ は残す）
    FFMPEG_EXTRA_LDFLAGS=$(printf '%s' " ${FFMPEG_EXTRA_LDFLAGS} " | sed -E 's/ -static / /g' | sed -E 's/^ +//;s/ +$//')
    rm -rf "${FFMPEG_INSTALL_DIR}"
    mkdir -p "${FFMPEG_INSTALL_DIR}"
fi
PKG_CONFIG_PATH=${PKG_CONFIG_PATH_FFMPEG} \
./configure \
--prefix=${FFMPEG_INSTALL_DIR} \
$PKG_CONFIG_FLAGS \
--arch="${FFMPEG_ARCH}" \
--target-os="${FFMPEG_TARGET_OS}" \
--enable-version3 \
--disable-doc \
--disable-libcurl \
$SWSCALE_ARG \
$FFMPEG_DISABLE_ASM \
$GPL_LIBS \
$ENCODER_LIBS \
--disable-outdevs \
--disable-debug \
$FFMPEG_LIBRARY_TYPE_FLAGS \
$FFMPEG_X86_DISABLE_FLAGS \
$FFMPEG_THREAD_FLAGS \
--disable-dxva2 \
--disable-d3d11va \
$FFMPEG5_CUDA_DISABLE_FLAGS \
$FFMPEG_TSREPLACE_FLAGS \
--enable-bsfs \
--enable-swresample \
--disable-decoder=vorbis \
$FFMPEG_LIBVORBIS_FLAGS \
$FFMPEG_LIBSPEEX_FLAGS \
$FFMPEG_LIBMP3LAME_FLAGS \
$TWOLAME_LIBS \
$FFMPEG_FONTCONFIG_FLAGS \
$FFMPEG_LIBFRIBIDI_FLAGS \
$FFMPEG_LIBFREETYPE_FLAGS \
$SOXR_LIBS \
$FFMPEG_LIBOPUS_FLAGS \
$LIBBLURAY_LIBS \
$FFMPEG_LIBASS_FLAGS \
$FFMPEG_LIBDAV1D_FLAGS \
${FFMPEG_LIBVPL_FLAGS} \
$FFMPEG_LIBVPX_FLAGS \
${FFMPEG_NV_CODEC_FLAGS} \
--disable-mediafoundation \
--pkg-config-flags="--static" \
$ARIB_LIBS \
--extra-cflags="${BUILD_CCFLAGS} -I${INSTALL_DIR}/include ${FFMPEG_ARCH_CFLAGS}" \
--extra-ldflags="${FFMPEG_EXTRA_LDFLAGS}" \
$FFMPEG_EXTRA_LIBS
fi
if [ "$MINGWDIR" != "" ]; then
    force_mingw_static_iconv_pthread_in_ffmpeg_config "$FFMPEG_WORK_DIR"
    if [ "$FOR_AMTK" = "TRUE" ]; then
        force_mingw_static_z_bz2_lzma_in_ffmpeg_config "$FFMPEG_WORK_DIR"
        relax_ffmpeg40_gcc_errors "$FFMPEG_WORK_DIR"
    fi
fi
make clean && make -j$NJOBS && make install

if [ "$MINGWDIR" = "" ] && should_build LZMA; then
    FFMPEG_INSTALLED_PC_DIR="${FFMPEG_TMP_DIR}/lib/pkgconfig"
    if [ "$BUILD_EXE" = "FALSE" ] && [ "$FOR_AUDENC" = "FALSE" ]; then
        FFMPEG_INSTALLED_PC_DIR="${FFMPEG_INSTALL_DIR}/lib/pkgconfig"
    fi
    normalize_static_liblzma_pc_dir "${FFMPEG_INSTALLED_PC_DIR}"
fi

if [ "$MINGWDIR" != "" ]; then
    if [ "$BUILD_EXE" = "FALSE" ] && [ "$FOR_AUDENC" = "FALSE" ]; then
        # ライブラリ(DLL)ビルド: RELEASE_DIR (= FFMPEG_INSTALL_DIR) に成果物を集約
        mkdir -p ${FFMPEG_INSTALL_DIR}/bin
        mkdir -p ${FFMPEG_INSTALL_DIR}/lib
        mkdir -p ${FFMPEG_INSTALL_DIR}/include

        if should_build LIBASS_DLL; then
            cp -f -r $BUILD_DIR/$TARGET_ARCH/libass_dll/libass/libass-*.dll ${FFMPEG_INSTALL_DIR}/bin
            cp -f -r $BUILD_DIR/$TARGET_ARCH/libass_dll/libass/libass-*.def ${FFMPEG_INSTALL_DIR}/lib
            cp -f -r $BUILD_DIR/$TARGET_ARCH/libass_dll/libass/libass-*.lib ${FFMPEG_INSTALL_DIR}/lib
            cp -f -r $INSTALL_DIR/include/ass ${FFMPEG_INSTALL_DIR}/include
        fi

        if should_build LIBPLACEBO_DLL; then
            cp -f -r $BUILD_DIR/$TARGET_ARCH/libplacebo_dll/build/src/libplacebo-*.dll ${FFMPEG_INSTALL_DIR}/bin
            cp -f -r $BUILD_DIR/$TARGET_ARCH/libplacebo_dll/build/src/libplacebo-*.def ${FFMPEG_INSTALL_DIR}/lib
            cp -f -r $BUILD_DIR/$TARGET_ARCH/libplacebo_dll/build/src/libplacebo-*.lib ${FFMPEG_INSTALL_DIR}/lib
            cp -f -r $INSTALL_DIR/include/libplacebo ${FFMPEG_INSTALL_DIR}/include
        fi
    else
        # audenc/exe: 従来どおり FFMPEG_TMP_DIR から FFMPEG_WORK_DIR へ配置
        mkdir -p ${FFMPEG_WORK_DIR}/include
        mkdir -p ${FFMPEG_WORK_DIR}/lib/$VC_ARCH
        cp -f -r ${FFMPEG_TMP_DIR}/include/* ${FFMPEG_WORK_DIR}/include
        if [ -d "${FFMPEG_TMP_DIR}/bin" ]; then
            cp -f -r ${FFMPEG_TMP_DIR}/bin/*     ${FFMPEG_WORK_DIR}/lib/$VC_ARCH
        fi
        cp -f -r ${FFMPEG_TMP_DIR}/lib/*     ${FFMPEG_WORK_DIR}/lib/$VC_ARCH
        rm -rf   ${FFMPEG_WORK_DIR}/tmp
    fi
fi

if [ ${SKIP_SRC_ARCHIVE} = "FALSE" ]; then
    create_src_archive
fi
