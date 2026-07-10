#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Option-tab"
APP_DIR="$ROOT_DIR/dist/${APP_NAME}.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
BUILD_DIR="$ROOT_DIR/.build"

KEYCHAIN_PATH="$BUILD_DIR/option-tab-codesign.keychain"
KEYCHAIN_PASSWORD="option-tab"
CERT_NAME="Option-tab Self-Signed Code Signing"
CERT_CN="Option-tab Self-Signed Code Signing"

cd "$ROOT_DIR"
swift build -c release

pkill -x "$APP_NAME" 2>/dev/null || true
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
cp "$ROOT_DIR/.build/release/Option-tab" "$MACOS_DIR/Option-tab"

# Generate app icon and status-bar icon assets.
echo "Generating icon assets..."
swift "$ROOT_DIR/scripts/generate_icons.swift" "$BUILD_DIR"
mkdir -p "$CONTENTS_DIR/Resources"
cp "$BUILD_DIR/AppIcon.icns" "$CONTENTS_DIR/Resources/AppIcon.icns"
cp "$BUILD_DIR/status-bar-icon.png" "$CONTENTS_DIR/Resources/status-bar-icon.png"

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>Option-tab</string>
  <key>CFBundleIdentifier</key>
  <string>local.option-tab</string>
  <key>CFBundleName</key>
  <string>Option-tab</string>
  <key>CFBundleDisplayName</key>
  <string>Option-tab</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHumanReadableCopyright</key>
  <string>Copyright © 2026</string>
</dict>
</plist>
PLIST

# -----------------------------------------------------------------------------
# Code signing
# -----------------------------------------------------------------------------

find_apple_dev_identity() {
    # Prefer a real Apple Development / Mac Developer identity if one exists.
    security find-identity -v -p codesigning 2>/dev/null \
        | grep -E 'Apple Development|Mac Developer|Developer ID' \
        | head -1 \
        | sed -E 's/^.*"([^"]+)".*$/\1/'
}

ensure_self_signed_identity() {
    mkdir -p "$BUILD_DIR"

    # If the keychain already contains the cert, just unlock it.
    if [[ -f "$KEYCHAIN_PATH" ]]; then
        security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH" 2>/dev/null || true
        if security find-identity -v -p codesigning "$KEYCHAIN_PATH" 2>/dev/null | grep -q "$CERT_NAME"; then
            return 0
        fi
    fi

    echo "Creating a local self-signed code signing certificate for stable TCC permissions..."

    # Create a dedicated keychain.
    rm -f "$KEYCHAIN_PATH"
    security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH"
    security set-keychain-settings -t 3600 -u "$KEYCHAIN_PATH"
    security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH"

    # Generate private key + self-signed certificate with Code Signing EKU.
    local key_file="$BUILD_DIR/option-tab-codesign.key"
    local crt_file="$BUILD_DIR/option-tab-codesign.crt"
    local p12_file="$BUILD_DIR/option-tab-codesign.p12"
    local cnf_file="$BUILD_DIR/option-tab-codesign.cnf"

    rm -f "$key_file" "$crt_file" "$p12_file" "$cnf_file"

    cat > "$cnf_file" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = extensions

[dn]
CN = $CERT_CN

[extensions]
keyUsage = critical, digitalSignature
extendedKeyUsage = codeSigning
basicConstraints = critical, CA:FALSE
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid,issuer
EOF

    openssl genrsa -out "$key_file" 2048 >/dev/null 2>&1
    openssl req -new -x509 -key "$key_file" -out "$crt_file" -days 3650 -config "$cnf_file" >/dev/null 2>&1
    # Use legacy PBE algorithms so macOS `security import` can read the PKCS#12 file.
    openssl pkcs12 -export \
        -inkey "$key_file" -in "$crt_file" -out "$p12_file" \
        -passout pass:"$KEYCHAIN_PASSWORD" -name "$CERT_NAME" \
        -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1 \
        >/dev/null 2>&1

    # Import into the keychain and allow codesign to access it without UI prompts.
    if ! security import "$p12_file" -k "$KEYCHAIN_PATH" -P "$KEYCHAIN_PASSWORD" -T /usr/bin/codesign; then
        echo "Error: failed to import self-signed certificate into keychain." >&2
        return 1
    fi

    # Mark the certificate as trusted for code signing inside this keychain.
    # Without this, `security find-identity` / `codesign` will not consider it valid.
    security add-trusted-cert -k "$KEYCHAIN_PATH" -p codeSign "$crt_file"

    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH" >/dev/null 2>&1

    echo "Self-signed identity created: $CERT_NAME"
}

SIGN_IDENTITY=""

# 1. Try to use a real Apple developer identity first.
APPLE_IDENTITY="$(find_apple_dev_identity || true)"
if [[ -n "$APPLE_IDENTITY" ]]; then
    SIGN_IDENTITY="$APPLE_IDENTITY"
    echo "Using Apple developer identity: $SIGN_IDENTITY"
else
    # 2. Fall back to a local self-signed certificate.
    if ensure_self_signed_identity; then
        SIGN_IDENTITY="$CERT_NAME"
        echo "Using self-signed identity: $SIGN_IDENTITY"
        echo "WARNING: Self-signed certificates have no Apple Team ID. On macOS 14.6+"
        echo "         Screen Recording grants are tied to the binary CDHash, so you may"
        echo "         need to re-grant Screen Recording in System Settings after each build."
        echo "         Sign with an Apple Developer / Developer ID certificate for stable TCC."
    else
        echo "Warning: failed to create self-signed identity; falling back to ad-hoc signature." >&2
        echo "Screen Recording permission may reset after every rebuild." >&2
        SIGN_IDENTITY="-"
    fi
fi

# Unlock the keychain if we are using the self-signed one.
if [[ "$SIGN_IDENTITY" == "$CERT_NAME" ]]; then
    security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN_PATH"
    codesign --force --deep --sign "$SIGN_IDENTITY" --keychain "$KEYCHAIN_PATH" "$APP_DIR"
else
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
fi

codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "$APP_DIR"
