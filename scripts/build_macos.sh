#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
ARCH="$(uname -m)"
SKIP_PJSIP=0
SKIP_DMG=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [--arch arm64|x86_64|universal] [--universal] [--skip-pjsip] [--skip-dmg]

Options:
  --arch <arch>   Target architecture: arm64, x86_64, or universal (default: $(uname -m))
  --universal     Shorthand for --arch universal
  --skip-pjsip    Skip building PJSIP static libraries (assumes .build-deps/install/<arch> exists)
  --skip-dmg      Skip creating .dmg disk image
  -h, --help      Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --arch)
            if [[ $# -lt 2 ]]; then
                echo "Error: --arch requires a value (arm64, x86_64, or universal)." >&2
                exit 1
            fi
            ARCH="$2"
            shift 2
            ;;
        --universal)
            ARCH="universal"
            shift
            ;;
        --skip-pjsip)
            SKIP_PJSIP=1
            shift
            ;;
        --skip-dmg)
            SKIP_DMG=1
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
    arm64|x86_64|universal)
        ;;
    *)
        echo "Error: Unsupported --arch '$ARCH'. Must be arm64, x86_64, or universal." >&2
        exit 1
        ;;
esac

build_arch_binary() {
    local target_arch="$1"
    local pjsip_prefix="$ROOT_DIR/.build-deps/install/$target_arch"

    if [[ "$SKIP_PJSIP" -eq 0 ]]; then
        "$ROOT_DIR/scripts/build_pjsip.sh" --arch "$target_arch" >&2
    elif [[ ! -f "$pjsip_prefix/lib/libmasip_pjsip.a" ]]; then
        echo "Error: --skip-pjsip specified but '$pjsip_prefix/lib/libmasip_pjsip.a' does not exist." >&2
        exit 1
    fi

    echo "[build_macos] Building MASipApp release binary for $target_arch..." >&2
    MASIP_USE_REAL_PJSIP=1 \
    MASIP_PJSIP_PREFIX="$pjsip_prefix" \
        swift build --package-path "$ROOT_DIR" -c release --arch "$target_arch" >&2

    local bin_dir
    bin_dir="$(MASIP_USE_REAL_PJSIP=1 MASIP_PJSIP_PREFIX="$pjsip_prefix" swift build --package-path "$ROOT_DIR" -c release --arch "$target_arch" --show-bin-path)"
    if [[ -z "$bin_dir" || "$bin_dir" == *$'\n'* || ! -d "$bin_dir" ]]; then
        echo "Error: Unexpected --show-bin-path output: '$bin_dir'." >&2
        exit 1
    fi

    local bin_path="$bin_dir/MASipApp"

    if [[ ! -f "$bin_path" ]]; then
        echo "Error: Expected release binary not found at '$bin_path'." >&2
        exit 1
    fi

    echo "$bin_path"
}

ensure_local_dev_identity() {
    local cert_name="MASip Local Dev"
    if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "$cert_name"; then
        echo "$cert_name"
        return 0
    fi

    local openssl_bin=""
    if [[ -x "/usr/bin/openssl" ]]; then
        openssl_bin="/usr/bin/openssl"
    elif command -v openssl >/dev/null 2>&1; then
        openssl_bin="$(command -v openssl)"
    fi

    if [[ -z "$openssl_bin" || -n "${CI:-}" ]]; then
        return 1
    fi

    local login_keychain="$HOME/Library/Keychains/login.keychain-db"
    if [[ ! -f "$login_keychain" ]]; then
        return 1
    fi

    echo "[build_macos] Creating persistent self-signed code-signing identity '$cert_name'..." >&2
    local tmp_dir
    tmp_dir="$(mktemp -d)"
    local p12_pass="masip-local-dev"

    cat > "$tmp_dir/cert.cfg" <<EOF
[req]
distinguished_name = req_dn
x509_extensions = codesign_ext
prompt = no

[req_dn]
CN = $cert_name
O = MASip Local

[codesign_ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF

    if "$openssl_bin" req -x509 -newkey rsa:2048 -nodes \
        -keyout "$tmp_dir/key.pem" \
        -out "$tmp_dir/cert.pem" \
        -days 3650 \
        -config "$tmp_dir/cert.cfg" >/dev/null 2>&1 &&
       "$openssl_bin" pkcs12 -export \
        -inkey "$tmp_dir/key.pem" \
        -in "$tmp_dir/cert.pem" \
        -out "$tmp_dir/cert.p12" \
        -keypbe PBE-SHA1-3DES \
        -certpbe PBE-SHA1-3DES \
        -macalg sha1 \
        -passout "pass:$p12_pass" >/dev/null 2>&1 &&
       security import "$tmp_dir/cert.p12" \
        -k "$login_keychain" \
        -P "$p12_pass" \
        -T /usr/bin/codesign >/dev/null 2>&1; then
        security add-trusted-cert -d -r trustRoot -k "$login_keychain" "$tmp_dir/cert.pem" >/dev/null 2>&1 || true
        rm -rf "$tmp_dir"
        if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "$cert_name"; then
            echo "$cert_name"
            return 0
        fi
    fi

    rm -rf "$tmp_dir"
    return 1
}

sign_app_bundle() {
    local app_bundle="$1"

    if [[ -n "${APPLE_DEVELOPER_ID:-}" ]]; then
        echo "[build_macos] Signing with Apple Developer ID: $APPLE_DEVELOPER_ID"
        codesign --force --deep --options runtime --timestamp --sign "$APPLE_DEVELOPER_ID" "$app_bundle"
        codesign --verify --deep --strict --verbose=2 "$app_bundle"

        if [[ -n "${APPLE_NOTARY_KEY:-}" && -n "${APPLE_NOTARY_KEY_ID:-}" && -n "${APPLE_NOTARY_ISSUER:-}" ]]; then
            echo "[build_macos] Submitting app for Apple notarization (API Key)..."
            local notary_zip="$DIST_DIR/MASip-notarize.zip"
            rm -f "$notary_zip"
            ditto -c -k --keepParent "$app_bundle" "$notary_zip"
            xcrun notarytool submit "$notary_zip" \
                --key "$APPLE_NOTARY_KEY" \
                --key-id "$APPLE_NOTARY_KEY_ID" \
                --issuer "$APPLE_NOTARY_ISSUER" \
                --wait
            rm -f "$notary_zip"
            xcrun stapler staple "$app_bundle"
        elif [[ -n "${APPLE_APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]]; then
            echo "[build_macos] Submitting app for Apple notarization (Apple ID)..."
            local notary_zip="$DIST_DIR/MASip-notarize.zip"
            rm -f "$notary_zip"
            ditto -c -k --keepParent "$app_bundle" "$notary_zip"
            xcrun notarytool submit "$notary_zip" \
                --apple-id "$APPLE_APPLE_ID" \
                --team-id "$APPLE_TEAM_ID" \
                --password "$APPLE_APP_PASSWORD" \
                --wait
            rm -f "$notary_zip"
            xcrun stapler staple "$app_bundle"
        fi
        return 0
    fi

    local local_identity=""
    if local_identity="$(ensure_local_dev_identity)"; then
        echo "[build_macos] Signing with local certificate: $local_identity"
        if codesign --force --deep --sign "$local_identity" "$app_bundle"; then
            return 0
        fi
        echo "[build_macos] Warning: Signing with '$local_identity' failed, falling back to ad-hoc signature." >&2
    else
        echo "[build_macos] Note: 'MASip Local Dev' certificate unavailable; falling back to ad-hoc signature (--sign -)." >&2
    fi

    codesign --force --deep --sign - "$app_bundle"
}

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/MASip.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

if [[ "$ARCH" == "universal" ]]; then
    BIN_ARM64="$(build_arch_binary arm64)"
    BIN_X86_64="$(build_arch_binary x86_64)"
    echo "[build_macos] Creating Universal Binary via lipo..."
    lipo -create "$BIN_ARM64" "$BIN_X86_64" -output "$APP_BUNDLE/Contents/MacOS/MASip"
else
    BIN_SINGLE="$(build_arch_binary "$ARCH")"
    cp "$BIN_SINGLE" "$APP_BUNDLE/Contents/MacOS/MASip"
fi

chmod +x "$APP_BUNDLE/Contents/MacOS/MASip"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

if [[ -f "$ROOT_DIR/Resources/AppIcon-1024.png" && -x "$ROOT_DIR/scripts/generate_icns.sh" ]]; then
    "$ROOT_DIR/scripts/generate_icns.sh" "$ROOT_DIR/Resources/AppIcon-1024.png" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

if [[ -f "$ROOT_DIR/Resources/HUONG_DAN_CAI_DAT.txt" ]]; then
    cp "$ROOT_DIR/Resources/HUONG_DAN_CAI_DAT.txt" "$APP_BUNDLE/Contents/Resources/HUONG_DAN_CAI_DAT.txt"
fi

echo "[build_macos] Binary architectures:"
lipo -info "$APP_BUNDLE/Contents/MacOS/MASip" || true

sign_app_bundle "$APP_BUNDLE"

if [[ "$SKIP_DMG" -eq 0 ]]; then
    if [[ "$ARCH" == "universal" ]]; then
        DMG_PATH="$DIST_DIR/MASip-Universal.dmg"
    else
        DMG_PATH="$DIST_DIR/MASip.dmg"
    fi

    STAGING_DIR="$DIST_DIR/.dmg-staging"
    rm -rf "$STAGING_DIR" "$DMG_PATH"
    mkdir -p "$STAGING_DIR"

    cp -R "$APP_BUNDLE" "$STAGING_DIR/MASip.app"
    ln -s /Applications "$STAGING_DIR/Applications"
    if [[ -f "$ROOT_DIR/Resources/HUONG_DAN_CAI_DAT.txt" ]]; then
        cp "$ROOT_DIR/Resources/HUONG_DAN_CAI_DAT.txt" "$STAGING_DIR/HUONG_DAN_CAI_DAT.txt"
    fi

    echo "[build_macos] Creating DMG at $DMG_PATH..."
    hdiutil create \
        -volname "MASip" \
        -srcfolder "$STAGING_DIR" \
        -ov \
        -format UDZO \
        "$DMG_PATH"

    rm -rf "$STAGING_DIR"

    if [[ -n "${APPLE_DEVELOPER_ID:-}" ]]; then
        codesign --force --sign "$APPLE_DEVELOPER_ID" "$DMG_PATH" || true
    fi

    echo "[build_macos] Created DMG: $DMG_PATH"
fi

echo "[build_macos] App bundle ready: $APP_BUNDLE"
