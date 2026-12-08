#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PJSIP_VERSION="2.15.1"
BCG729_VERSION="1.1.2"
ARCH="$(uname -m)"
FORCE_REBUILD=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [--arch arm64|x86_64] [--force]

Options:
  --arch <arch>   Target architecture: arm64 or x86_64 (default: $(uname -m))
  --force         Force rebuild even if libmasip_pjsip.a already exists
  -h, --help      Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --arch)
            if [[ $# -lt 2 ]]; then
                echo "Error: --arch requires a value (arm64 or x86_64)." >&2
                exit 1
            fi
            ARCH="$2"
            shift 2
            ;;
        --force)
            FORCE_REBUILD=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: Unknown option '$1'" >&2
            usage >&2
            exit 1
            ;;
    esac
done

case "$ARCH" in
    arm64|x86_64)
        ;;
    *)
        echo "Error: Unsupported architecture '$ARCH'. Must be 'arm64' or 'x86_64'." >&2
        exit 1
        ;;
esac

if [[ -n "${HOMEBREW_PREFIX:-}" ]]; then
    HB_PREFIX="$HOMEBREW_PREFIX"
elif [[ "$ARCH" == "arm64" ]]; then
    HB_PREFIX="/opt/homebrew"
else
    HB_PREFIX="/usr/local"
fi

if [[ ! -d "$HB_PREFIX" ]]; then
    echo "Error: Homebrew prefix not found at '$HB_PREFIX' for architecture '$ARCH'." >&2
    echo "Hint: Set HOMEBREW_PREFIX or install Homebrew for $ARCH." >&2
    exit 1
fi

export PATH="$HB_PREFIX/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

SRC_ROOT="$ROOT_DIR/.build-deps/src"
TARBALL_PATH="$SRC_ROOT/pjproject-${PJSIP_VERSION}.tar.gz"
SRC_DIR="$SRC_ROOT/pjproject-${PJSIP_VERSION}"
BUILD_DIR="$ROOT_DIR/.build-deps/build/$ARCH"
INSTALL_DIR="$ROOT_DIR/.build-deps/install/$ARCH"
OUTPUT_LIB="$INSTALL_DIR/lib/libmasip_pjsip.a"

if [[ "$FORCE_REBUILD" -eq 0 && -f "$OUTPUT_LIB" && -f "$INSTALL_DIR/include/pjsua-lib/pjsua.h" ]]; then
    echo "[build_pjsip] Using cached static library: $OUTPUT_LIB"
    exit 0
fi

REQUIRED_FORMULAS=(openssl@3 opus libbcg729 cmake pkg-config autoconf automake)
MISSING_FORMULAS=()

for tool in cmake pkg-config autoconf automake; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        MISSING_FORMULAS+=("$tool")
    fi
done

OPENSSL_PREFIX="$HB_PREFIX/opt/openssl@3"
OPUS_PREFIX="$HB_PREFIX/opt/opus"
BCG729_PREFIX="$HB_PREFIX/opt/libbcg729"
STATIC_BCG729_PREFIX="$ROOT_DIR/.build-deps/deps/$ARCH/bcg729"

[[ -d "$OPENSSL_PREFIX" ]] || MISSING_FORMULAS+=("openssl@3")
[[ -d "$OPUS_PREFIX" ]] || MISSING_FORMULAS+=("opus")

if [[ ${#MISSING_FORMULAS[@]} -gt 0 ]]; then
    # Deduplicate formula list
    UNIQUE_MISSING=()
    for f in "${MISSING_FORMULAS[@]}"; do
        already=0
        for u in "${UNIQUE_MISSING[@]:-}"; do
            if [[ "$u" == "$f" ]]; then
                already=1
                break
            fi
        done
        if [[ "$already" -eq 0 ]]; then
            UNIQUE_MISSING+=("$f")
        fi
    done

    echo "Error: Missing Homebrew dependencies for architecture '$ARCH' in '$HB_PREFIX':" >&2
    printf '  - %s\n' "${UNIQUE_MISSING[@]}" >&2
    echo "" >&2
    if [[ "$ARCH" == "x86_64" && "$(uname -m)" == "arm64" ]]; then
        echo "Run (Rosetta Intel Homebrew):" >&2
        echo "  arch -x86_64 $HB_PREFIX/bin/brew install ${REQUIRED_FORMULAS[*]}" >&2
    else
        echo "Run:" >&2
        echo "  $HB_PREFIX/bin/brew install ${REQUIRED_FORMULAS[*]}" >&2
    fi
    exit 1
fi

CORE_STATIC_LIBS=(
    "$OPENSSL_PREFIX/lib/libssl.a"
    "$OPENSSL_PREFIX/lib/libcrypto.a"
    "$OPUS_PREFIX/lib/libopus.a"
)

for lib_path in "${CORE_STATIC_LIBS[@]}"; do
    if [[ ! -f "$lib_path" ]]; then
        echo "Error: Required static library not found: $lib_path" >&2
        echo "Ensure Homebrew formulas (openssl@3, opus) for '$ARCH' include static archives (.a) in lib/." >&2
        exit 1
    fi
done

mkdir -p "$SRC_ROOT" "$BUILD_DIR" "$INSTALL_DIR"
NCPU="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

build_static_bcg729() {
    local bcg_tarball="$SRC_ROOT/bcg729-${BCG729_VERSION}.tar.gz"
    local bcg_src="$SRC_ROOT/bcg729-${BCG729_VERSION}"
    local bcg_build="$ROOT_DIR/.build-deps/build/$ARCH-bcg729"
    local bcg_primary="https://github.com/BelledonneCommunications/bcg729/archive/refs/tags/${BCG729_VERSION}.tar.gz"
    local bcg_fallback="https://codeload.github.com/BelledonneCommunications/bcg729/tar.gz/refs/tags/${BCG729_VERSION}"

    if [[ ! -d "$bcg_src" ]]; then
        if [[ ! -f "$bcg_tarball" ]]; then
            echo "[build_pjsip] Downloading bcg729 ${BCG729_VERSION}..."
            if ! curl -fSL --retry 3 --retry-delay 2 "$bcg_primary" -o "$bcg_tarball.tmp"; then
                echo "[build_pjsip] Primary bcg729 URL failed, trying fallback URL..."
                if ! curl -fSL --retry 3 --retry-delay 2 "$bcg_fallback" -o "$bcg_tarball.tmp"; then
                    rm -f "$bcg_tarball.tmp"
                    echo "[build_pjsip] Download failed, falling back to git clone tag ${BCG729_VERSION}..."
                    git clone --depth 1 --branch "${BCG729_VERSION}" https://github.com/BelledonneCommunications/bcg729.git "$bcg_src"
                else
                    mv "$bcg_tarball.tmp" "$bcg_tarball"
                fi
            else
                mv "$bcg_tarball.tmp" "$bcg_tarball"
            fi
        fi

        if [[ ! -d "$bcg_src" ]]; then
            if ! tar -tzf "$bcg_tarball" >/dev/null 2>&1; then
                echo "Error: Downloaded bcg729 archive is corrupted: $bcg_tarball" >&2
                rm -f "$bcg_tarball"
                exit 1
            fi
            echo "[build_pjsip] Extracting bcg729 ${BCG729_VERSION}..."
            tar -xzf "$bcg_tarball" -C "$SRC_ROOT"
        fi
    fi

    echo "[build_pjsip] Building static libbcg729.a for $ARCH into $STATIC_BCG729_PREFIX..."
    rm -rf "$bcg_build" "$STATIC_BCG729_PREFIX"
    mkdir -p "$bcg_build" "$STATIC_BCG729_PREFIX"

    cmake -S "$bcg_src" -B "$bcg_build" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$STATIC_BCG729_PREFIX" \
        -DCMAKE_INSTALL_LIBDIR=lib \
        -DENABLE_STATIC=YES \
        -DENABLE_SHARED=NO \
        -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
        -DCMAKE_POLICY_VERSION_MINIMUM=3.5

    cmake --build "$bcg_build" -j "$NCPU"
    cmake --install "$bcg_build"

    if [[ ! -f "$STATIC_BCG729_PREFIX/lib/libbcg729.a" ]]; then
        echo "Error: Failed to build static libbcg729.a at $STATIC_BCG729_PREFIX/lib/libbcg729.a" >&2
        exit 1
    fi
}

if [[ -f "$BCG729_PREFIX/lib/libbcg729.a" ]]; then
    echo "[build_pjsip] Using Homebrew static libbcg729.a at $BCG729_PREFIX/lib/libbcg729.a"
else
    echo "[build_pjsip] Static $BCG729_PREFIX/lib/libbcg729.a not found (Homebrew bottle may be dylib-only)."
    if [[ -f "$STATIC_BCG729_PREFIX/lib/libbcg729.a" ]]; then
        echo "[build_pjsip] Using cached static libbcg729.a at $STATIC_BCG729_PREFIX/lib/libbcg729.a"
    else
        build_static_bcg729
    fi
    BCG729_PREFIX="$STATIC_BCG729_PREFIX"
fi

REQUIRED_STATIC_LIBS=(
    "${CORE_STATIC_LIBS[@]}"
    "$BCG729_PREFIX/lib/libbcg729.a"
)

if [[ ! -d "$SRC_DIR" ]]; then
    PRIMARY_URL="https://github.com/pjsip/pjproject/archive/refs/tags/${PJSIP_VERSION}.tar.gz"
    FALLBACK_URL="https://codeload.github.com/pjsip/pjproject/tar.gz/refs/tags/${PJSIP_VERSION}"

    if [[ ! -f "$TARBALL_PATH" ]]; then
        echo "[build_pjsip] Downloading pjproject ${PJSIP_VERSION}..."
        if ! curl -fSL --retry 3 --retry-delay 2 "$PRIMARY_URL" -o "$TARBALL_PATH.tmp"; then
            echo "[build_pjsip] Primary URL failed, trying fallback URL..."
            if ! curl -fSL --retry 3 --retry-delay 2 "$FALLBACK_URL" -o "$TARBALL_PATH.tmp"; then
                rm -f "$TARBALL_PATH.tmp"
                echo "[build_pjsip] Download failed, falling back to git clone tag ${PJSIP_VERSION}..."
                git clone --depth 1 --branch "${PJSIP_VERSION}" https://github.com/pjsip/pjproject.git "$SRC_DIR"
            else
                mv "$TARBALL_PATH.tmp" "$TARBALL_PATH"
            fi
        else
            mv "$TARBALL_PATH.tmp" "$TARBALL_PATH"
        fi
    fi

    if [[ ! -d "$SRC_DIR" ]]; then
        if ! tar -tzf "$TARBALL_PATH" >/dev/null 2>&1; then
            echo "Error: Downloaded archive is corrupted: $TARBALL_PATH" >&2
            rm -f "$TARBALL_PATH"
            exit 1
        fi
        echo "[build_pjsip] Extracting pjproject ${PJSIP_VERSION}..."
        tar -xzf "$TARBALL_PATH" -C "$SRC_ROOT"
    fi
fi

if [[ ! -f "$SRC_DIR/aconfigure" && ! -f "$SRC_DIR/configure" ]]; then
    echo "Error: pjproject source directory looks incomplete: $SRC_DIR" >&2
    exit 1
fi

echo "[build_pjsip] Preparing build directory for $ARCH..."
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"
cp -R "$SRC_DIR"/. "$BUILD_DIR"/

CONFIG_SITE_H="$BUILD_DIR/pjlib/include/pj/config_site.h"
cat > "$CONFIG_SITE_H" <<'EOF'
#ifndef __PJ_CONFIG_SITE_H__
#define __PJ_CONFIG_SITE_H__

#define PJ_CONFIG_MINIMAL_SIZE 0
#define PJMEDIA_HAS_VIDEO 0
#define PJSUA_HAS_VIDEO 0
#define PJSUA_MAX_CALLS 16
#define PJSUA_MAX_ACC 16
#define PJMEDIA_HAS_OPUS_CODEC 1
#define PJMEDIA_HAS_BCG729 1
#define PJ_HAS_SSL_SOCK 1

#endif /* __PJ_CONFIG_SITE_H__ */
EOF

HOST_ARCH="$(uname -m)"
CONFIGURE_ARGS=(
    "--prefix=$INSTALL_DIR"
    "--disable-video"
    "--disable-ffmpeg"
    "--disable-v4l2"
    "--disable-sdl"
    "--with-ssl=$OPENSSL_PREFIX"
    "--with-opus=$OPUS_PREFIX"
    "--with-bcg729=$BCG729_PREFIX"
)

if [[ "$HOST_ARCH" != "$ARCH" ]]; then
    if [[ "$ARCH" == "x86_64" ]]; then
        CONFIGURE_ARGS+=("--host=x86_64-apple-darwin")
    elif [[ "$ARCH" == "arm64" ]]; then
        CONFIGURE_ARGS+=("--host=aarch64-apple-darwin")
    fi
fi

export PKG_CONFIG_PATH="$OPENSSL_PREFIX/lib/pkgconfig:$OPUS_PREFIX/lib/pkgconfig:$BCG729_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export CFLAGS="-arch $ARCH -mmacosx-version-min=13.0 -O2"
export CXXFLAGS="-arch $ARCH -mmacosx-version-min=13.0 -O2"
export LDFLAGS="-arch $ARCH -mmacosx-version-min=13.0"

pushd "$BUILD_DIR" >/dev/null
echo "[build_pjsip] Configuring pjproject ${PJSIP_VERSION} ($ARCH)..."
./configure "${CONFIGURE_ARGS[@]}"

echo "[build_pjsip] Building dependencies and PJSIP libraries ($ARCH, -j$NCPU)..."
make dep
make -j"$NCPU"
rm -rf "$INSTALL_DIR"
mkdir -p "$INSTALL_DIR"
make install
popd >/dev/null

PJSIP_STATIC_LIBS=()
while IFS= read -r lib; do
    if [[ "$(basename "$lib")" != "libmasip_pjsip.a" ]]; then
        PJSIP_STATIC_LIBS+=("$lib")
    fi
done < <(find "$INSTALL_DIR/lib" -maxdepth 1 -name '*.a' | sort)

if [[ ${#PJSIP_STATIC_LIBS[@]} -eq 0 ]]; then
    echo "Error: No static libraries (.a) produced in $INSTALL_DIR/lib" >&2
    exit 1
fi

ALL_LIBS=("${PJSIP_STATIC_LIBS[@]}" "${REQUIRED_STATIC_LIBS[@]}")

echo "[build_pjsip] Combining ${#ALL_LIBS[@]} static archives into $OUTPUT_LIB..."
libtool -static -o "$OUTPUT_LIB" "${ALL_LIBS[@]}"

if [[ ! -f "$OUTPUT_LIB" ]]; then
    echo "Error: Failed to create $OUTPUT_LIB" >&2
    exit 1
fi

echo "[build_pjsip] Done: $OUTPUT_LIB"
lipo -info "$OUTPUT_LIB" || true
