# =============================================================================
# build_ffmpeg_softdec_ohos.sh — FFmpeg 软件解码库 OHOS 交叉编译
# ARM64 adds native LGPL H.264/HEVC decoders; the existing x86_64 scope is unchanged.
#
# 用法 (Git Bash/macOS):
#   export DEVECO_SDK_HOME="/Applications/DevEco-Studio.app/Contents/sdk"
#   ./scripts/build_ffmpeg_softdec_ohos.sh [arm64|x86_64|all]
#
# 输出:
#   libs/ffmpeg-ohos/arm64-v8a/{include,lib/libavcodec.a,lib/libavutil.a,lib/libswscale.a}
#   libs/ffmpeg-ohos/x86_64/{include,lib/libavcodec.a,lib/libavutil.a,lib/libswscale.a}
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
FFMPEG_VER="8.1.2"
FFMPEG_SHA256="464beb5e7bf0c311e68b45ae2f04e9cc2af88851abb4082231742a74d97b524c"
FFMPEG_GIT_COMMIT="38b88335f99e76ed89ff3c93f877fdefce736c13"
FFMPEG_GIT_SHA256="2ae7e42343cfffb811d15cfe98b6d005f082595fcdf034d30a4ff90cfed9f9c6"
SRC_ROOT="$PROJECT_DIR/build/ffmpeg-src"
FFMPEG_SRC="$SRC_ROOT/ffmpeg-${FFMPEG_VER}"
OUT_ROOT="$PROJECT_DIR/libs/ffmpeg-ohos"
BUILD_ROOT="$PROJECT_DIR/build/ffmpeg-ohos"
. "$SCRIPT_DIR/resolve_ohos_sdk.sh"

OHOS_SDK="$(resolve_ohos_sdk)"
# Environment variables supplied by PowerShell commonly use backslashes.
# Normalize before comparing or passing paths into FFmpeg's shell configure.
OHOS_SDK="${OHOS_SDK//\\//}"
# FFmpeg configure 会把 --cc 按空格拆分，SDK 路径必须无空格。
# DevEco 默认安装路径在 Windows 下通常可用 8.3 短路径访问。
if [[ "$OHOS_SDK" == "C:/Program Files/Huawei/DevEco Studio/sdk" ]]; then
    OHOS_SDK="C:/PROGRA~1/Huawei/DEVECO~1/sdk"
fi
OHOS_NATIVE="$(ohos_native_root "$OHOS_SDK")"
OHOS_LLVM="$OHOS_NATIVE/llvm/bin"
OHOS_SYSROOT="$OHOS_NATIVE/sysroot"

find_tool() {
    local name="$1"
    if [ -f "$OHOS_LLVM/${name}.exe" ]; then
        echo "$OHOS_LLVM/${name}.exe"
    elif [ -f "$OHOS_LLVM/${name}" ]; then
        echo "$OHOS_LLVM/${name}"
    else
        echo ""
    fi
}

CLANG="$(find_tool clang)"
AR="$(find_tool llvm-ar)"
RANLIB="$(find_tool llvm-ranlib)"
STRIP="$(find_tool llvm-strip)"

if [ -z "$CLANG" ] || [ -z "$AR" ] || [ -z "$RANLIB" ]; then
    echo "ERROR: OHOS LLVM tools not found under: $OHOS_LLVM"
    echo "Set DEVECO_SDK_HOME to your DevEco Studio SDK path."
    exit 1
fi

if [ ! -d "$OHOS_SYSROOT" ]; then
    echo "ERROR: OHOS sysroot not found: $OHOS_SYSROOT"
    exit 1
fi

prepare_source() {
    mkdir -p "$SRC_ROOT"
    local tarball="$SRC_ROOT/ffmpeg-${FFMPEG_VER}.tar.xz"
    local git_tarball="$SRC_ROOT/ffmpeg-git-${FFMPEG_GIT_COMMIT}.tar.gz"
    if [ ! -f "$tarball" ] && [ ! -f "$git_tarball" ]; then
        echo "=== Downloading FFmpeg ${FFMPEG_VER} ==="
        if ! curl --fail --location --connect-timeout 10 --max-time 60 -o "${tarball}.download" \
            "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VER}.tar.xz"; then
            curl --fail --location --connect-timeout 10 --max-time 60 -o "${git_tarball}.download" \
                "https://codeload.github.com/FFmpeg/FFmpeg/tar.gz/${FFMPEG_GIT_COMMIT}"
            [ "$(sha256_file "${git_tarball}.download")" = "$FFMPEG_GIT_SHA256" ] || return 1
            mv "${git_tarball}.download" "$git_tarball"
        else
            [ "$(sha256_file "${tarball}.download")" = "$FFMPEG_SHA256" ] || return 1
            mv "${tarball}.download" "$tarball"
        fi
    fi
    # Revalidate both the archive and every extracted file, including reuse.
    FFMPEG_SRC="$(python3 "$SCRIPT_DIR/prepare_ffmpeg_source.py" --release-archive "$tarball" \
        --git-archive "$git_tarball" --output-root "$SRC_ROOT")"
}

build_ffmpeg() {
    local target="$1"      # aarch64-linux-ohos / x86_64-linux-ohos
    local abi="$2"         # arm64-v8a / x86_64
    local arch="$3"        # aarch64 / x86_64
    local outdir="$OUT_ROOT/$abi"
    local workdir="$BUILD_ROOT/$abi"

    echo ""
    echo "============================================"
    echo "=== Building FFmpeg soft decoder for $abi ==="
    echo "============================================"

    rm -rf "$workdir"
    mkdir -p "$workdir" "$outdir"

    pushd "$workdir" >/dev/null

    local cflags="--target=${target} --sysroot=${OHOS_SYSROOT} -fPIC -O3 -D__MUSL__ -ffile-prefix-map=${PROJECT_DIR}=PROJECT_ROOT -ffile-prefix-map=${OHOS_NATIVE}=OHOS_NATIVE -ffile-prefix-map=${FFMPEG_SRC}=FFMPEG_SOURCE"
    local ldflags="--target=${target} --sysroot=${OHOS_SYSROOT}"
    local asm_flags=(--enable-asm --enable-inline-asm)
    local media_flags=()
    if [ "$arch" = "aarch64" ]; then
        # AArch64 guarantees Advanced SIMD. FFmpeg's VP9 NEON assembly is the
        # primary throughput path on HarmonyOS phones and tablets.
        asm_flags+=(--enable-neon)
        media_flags+=(--enable-decoder=h264 --enable-decoder=hevc --enable-parser=h264 --enable-parser=hevc)
    else
        # Keep the emulator ABI linkable. FFmpeg 8.1.2 x86 NASM objects use
        # absolute references to shared constants when linked into OHOS's
        # shared NAPI library; ARM64 is the production device target and gets
        # the full SIMD path above.
        asm_flags=(--disable-asm)
    fi

    "$FFMPEG_SRC/configure" \
        --prefix="$outdir" \
        --target-os=linux \
        --arch="$arch" \
        --enable-cross-compile \
        --cc="$CLANG" \
        --ar="$AR" \
        --ranlib="$RANLIB" \
        --strip="${STRIP:-$RANLIB}" \
        --extra-cflags="$cflags" \
        --extra-ldflags="$ldflags" \
        --enable-static \
        --disable-shared \
        --enable-pic \
        --disable-gpl \
        --disable-nonfree \
        "${asm_flags[@]}" \
        --disable-autodetect \
        --disable-programs \
        --disable-doc \
        --disable-debug \
        --disable-network \
        --disable-avdevice \
        --disable-avfilter \
        --disable-avformat \
        --disable-swresample \
        --enable-avcodec \
        --enable-avutil \
        --enable-swscale \
        --disable-everything \
        --enable-decoder=vp8 \
        --enable-decoder=vp9 \
        --enable-decoder=av1 \
        --enable-parser=vp8 \
        --enable-parser=vp9 \
        --enable-parser=av1 \
        ${media_flags[@]+"${media_flags[@]}"} \
        --disable-iconv \
        --disable-zlib \
        --disable-bzlib \
        --disable-lzma

    # Configuration strings otherwise embed machine-specific project/SDK paths.
    # This changes only the generated diagnostic literal, never configure results.
    python3 - "$workdir/config.h" "$PROJECT_DIR" "$OHOS_NATIVE" "$FFMPEG_SRC" <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
lines = path.read_text().splitlines(keepends=True)
for i, line in enumerate(lines):
    if line.startswith('#define FFMPEG_CONFIGURATION '):
        lines[i] = line.replace(sys.argv[4], 'FFMPEG_SOURCE').replace(sys.argv[2], 'PROJECT_ROOT').replace(sys.argv[3], 'OHOS_NATIVE')
path.write_text(''.join(lines))
PY

    local make_cmd="${MAKE:-make}"
    if ! command -v "$make_cmd" >/dev/null 2>&1; then
        if command -v mingw32-make >/dev/null 2>&1; then
            make_cmd="mingw32-make"
        else
            echo "ERROR: make not found. Install MSYS2 make or ensure mingw32-make is in PATH."
            exit 1
        fi
    fi

    local make_shell_args=()
    if [ "$make_cmd" = "mingw32-make" ]; then
        local project_win
        project_win="$(cygpath -m "$PROJECT_DIR")"
        # Strawberry mingw32-make does not understand MSYS /c/... paths.
        # Convert generated FFmpeg make/config paths to Windows style and run recipes through Git sh.
        find "$workdir" -type f -exec sed -i "s|$PROJECT_DIR|$project_win|g" {} +
        if [ "$arch" = "aarch64" ]; then
            # mingw32-make resolves FFmpeg's uppercase .S prerequisites as
            # lowercase .s through VPATH. Mirror them with the expected case;
            # the generated ASFLAGS below preserve C-preprocessor semantics.
            while IFS= read -r -d '' asm_source; do
                local asm_relative="${asm_source#"$FFMPEG_SRC"/}"
                local asm_compat="$workdir/${asm_relative%.S}.s"
                mkdir -p "$(dirname "$asm_compat")"
                cp -f "$asm_source" "$asm_compat"
                find "$(dirname "$asm_source")" -maxdepth 1 -type f -name '*.h' \
                    -exec cp -f {} "$(dirname "$asm_compat")/" \;
            done < <(find "$FFMPEG_SRC" -type f -name '*.S' -print0)
            sed -i '/^ASFLAGS=/ s|$| -x assembler-with-cpp|' "$workdir/ffbuild/config.mak"
        fi
        make_shell_args+=("SHELL=C:/PROGRA~1/Git/usr/bin/sh.exe")
    fi

    "$make_cmd" -j"$(jobs_count)" ${make_shell_args[@]+"${make_shell_args[@]}"}
    "$make_cmd" install ${make_shell_args[@]+"${make_shell_args[@]}"}

    python3 - "$outdir/lib/pkgconfig" <<'PY'
from pathlib import Path
import sys
for path in Path(sys.argv[1]).glob('*.pc'):
    lines = path.read_text().splitlines()
    values = {'prefix': '${pcfiledir}/../..', 'exec_prefix': '${prefix}',
              'libdir': '${prefix}/lib', 'includedir': '${prefix}/include'}
    path.write_bytes(('\n'.join(line.split('=', 1)[0] + '=' + values[line.split('=', 1)[0]]
                              if line.split('=', 1)[0] in values else line for line in lines) + '\n').encode())
PY

    # mingw32-make + Windows paths can miss header installation even when libs install correctly.
    # Copy public headers explicitly from source and generated build dirs.
    for lib in libavcodec libavutil libswscale; do
        mkdir -p "$outdir/include/$lib"
        cp -f "$FFMPEG_SRC/$lib"/*.h "$outdir/include/$lib/"
        if [ -d "$workdir/$lib" ]; then
            cp -f "$workdir/$lib"/*.h "$outdir/include/$lib/" 2>/dev/null || true
        fi
    done

    python3 - "$outdir" "$workdir" "$FFMPEG_SRC" "$CLANG" "$abi" "$target" "$OHOS_NATIVE" <<'PY'
from pathlib import Path
import hashlib, json, re, subprocess, sys
outdir, workdir, source = map(Path, sys.argv[1:4])
config = (workdir / 'config.h').read_text()
components = (workdir / 'config_components.h').read_text()
assert re.search(r'^#define CONFIG_GPL 0$', config, re.M)
assert re.search(r'^#define CONFIG_NONFREE 0$', config, re.M)
configuration = next(line for line in config.splitlines() if line.startswith('#define FFMPEG_CONFIGURATION '))
package = json.loads((Path(sys.argv[7]) / 'oh-uni-package.json').read_text())
metadata = {'schema': 1, 'abi': sys.argv[5], 'target': sys.argv[6],
            'compiler': subprocess.check_output([sys.argv[4], '--version'], text=True).splitlines()[0],
            'nativeSdkDeclaredApi': package['apiVersion'], 'nativeSdkVersion': package['version'],
            'source': json.loads(source.with_suffix('.json').read_text()),
            'gplEnabled': False, 'nonfreeEnabled': False, 'diagnosticConfiguration': configuration,
            'decoders': {name: bool(re.search(r'^#define CONFIG_' + name.upper() + r'_DECODER 1$', components, re.M))
                         for name in ['h264', 'hevc', 'vp8', 'vp9', 'av1']},
            'libraries': {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted((outdir / 'lib').glob('*.a'))},
            'runtimeCodecAcceptance': False}
(outdir / 'BUILD_METADATA.json').write_bytes((json.dumps(metadata, indent=2) + '\n').encode())
PY

    popd >/dev/null

    echo "=== FFmpeg $abi built ==="
    ls -lh "$outdir/lib/libavcodec.a" "$outdir/lib/libavutil.a" "$outdir/lib/libswscale.a"
}

prepare_source

target_arch="${1:-all}"
case "$target_arch" in
    arm64|arm64-v8a)
        build_ffmpeg "aarch64-linux-ohos" "arm64-v8a" "aarch64"
        ;;
    x86_64)
        build_ffmpeg "x86_64-linux-ohos" "x86_64" "x86_64"
        ;;
    all)
        build_ffmpeg "aarch64-linux-ohos" "arm64-v8a" "aarch64"
        build_ffmpeg "x86_64-linux-ohos" "x86_64" "x86_64"
        ;;
    *)
        echo "Usage: $0 [arm64|x86_64|all]"
        exit 1
        ;;
esac

echo ""
echo "=== FFmpeg soft decoder build complete ==="
echo "Output: $OUT_ROOT"
find "$OUT_ROOT" -name "libavcodec.a" -o -name "libavutil.a" -o -name "libswscale.a" | sort
