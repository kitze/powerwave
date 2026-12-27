#!/bin/bash
# Build, Developer-ID sign, notarize, staple, and Sparkle-sign PowerWave.app (and bundled PowerWaveAudio.driver)
# on Apple Silicon Mac Studio for ReleaseFlow auto-updates.
#
# Usage:
#   Scripts/build-release.sh OUTPUT-DIRECTORY [--version X.Y.Z] [--dev] [--skip-notarize] [--ad-hoc]
set -euo pipefail

die() { echo "build-release: $*" >&2; exit 1; }
cd "$(dirname "$0")/.."
root="$PWD"

out="${1:?usage: Scripts/build-release.sh OUTPUT-DIRECTORY [--version X.Y.Z] [--dev] [--skip-notarize] [--ad-hoc]}"
shift
version="1.4.0"
is_dev=0
skip_notarize=0
ad_hoc=0
while [ $# -gt 0 ]; do
    case "$1" in
        --version) version="${2:?--version needs X.Y.Z}"; shift 2 ;;
        --dev) is_dev=1; shift ;;
        --skip-notarize) skip_notarize=1; shift ;;
        --ad-hoc) ad_hoc=1; skip_notarize=1; shift ;;
        *) die "unknown option: $1" ;;
    esac
done
case "$out" in /*) ;; *) out="$root/$out" ;; esac

version="${version#v}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][A-Za-z0-9.]+)?$ ]] || die "bad version: $version"
[ "$(uname -s)/$(uname -m)" = Darwin/arm64 ] || die "build on an Apple-silicon Mac"

export PATH="/opt/homebrew/bin:$HOME/.local/bin:/usr/local/bin:$PATH"

if [ "$is_dev" = 1 ]; then
    app_name="PowerWave Dev"
    bundle_id="io.kitze.powerwave.dev"
    feed_url=""
    sparkle_pub=""
    skip_notarize=1
else
    app_name="PowerWave"
    bundle_id="io.kitze.powerwave"
    feed_url="${SPARKLE_FEED_URL:-https://releaseflow.net/kitze/powerwave/sparkle/appcast.xml}"
    if [ -f "$root/Scripts/powerwave-sparkle-public-ed-key.txt" ]; then
        sparkle_pub="$(grep -v '^#' "$root/Scripts/powerwave-sparkle-public-ed-key.txt" | tr -d '[:space:]')"
    elif [ -f "$root/Scripts/voxcore-sparkle-public-ed-key.txt" ]; then
        sparkle_pub="$(grep -v '^#' "$root/Scripts/voxcore-sparkle-public-ed-key.txt" | tr -d '[:space:]')"
    else
        sparkle_pub=""
    fi
fi

sparkle_priv="${SPARKLE_PRIVATE_KEY_FILE:-$HOME/.config/powerwave-release/powerwave-sparkle-ed-private.key}"
if [ ! -f "$sparkle_priv" ] && [ -f "$HOME/.config/voxcore-release/voxcore-sparkle-ed-private.key" ]; then
    sparkle_priv="$HOME/.config/voxcore-release/voxcore-sparkle-ed-private.key"
fi
notary_env="${NOTARY_ENV_FILE:-$HOME/.config/pip-ios-release/env}"
sparkle_bin_dir="${SPARKLE_BIN_DIR:-$HOME/agent-work/cache/riff/Sparkle-2.11.0/bin}"
scratch_dir="${POWERWAVE_BUILD_DIR:-${VOXCORE_BUILD_DIR:-$root/.build}}"

identity="${CODE_SIGN_IDENTITY:-}"
keychain="${CODE_SIGN_KEYCHAIN:-}"
if [ "$ad_hoc" = 0 ] && [ -z "$identity" ]; then
    if [ -n "$keychain" ]; then
        identity="$(security find-identity -v -p codesigning "$keychain" | awk '/Developer ID Application/ { print $2; exit }')"
    else
        identity="$(security find-identity -v -p codesigning | awk '/Developer ID Application/ { print $2; exit }')"
    fi
    [ -n "$identity" ] || die "no Developer ID Application signing identity found"
fi

for tool in swift clang python3 codesign security xcrun hdiutil ditto shasum; do
    command -v "$tool" >/dev/null || die "missing tool: $tool"
done

rm -rf "$out"
app="$out/${app_name}.app"
work="$out/work"
drv_dir="$work/PowerWaveAudio.driver"
mkdir -p "$work" "$drv_dir/Contents/MacOS" "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"

echo "build-release: compiling CoreAudio HAL driver (PowerWaveAudio.driver $version)..."
cp "$root/driver/Info.plist" "$drv_dir/Contents/Info.plist"
python3 - "$drv_dir/Contents/Info.plist" "$version" <<'PY'
import plistlib, sys
from pathlib import Path
p = Path(sys.argv[1])
version = sys.argv[2]
data = plistlib.loads(p.read_bytes())
data["CFBundleShortVersionString"] = version
data["CFBundleVersion"] = version
p.write_bytes(plistlib.dumps(data))
PY

clang -O3 -std=c11 -Wall -Wextra -dynamiclib \
    -arch arm64 \
    -framework CoreFoundation \
    -framework CoreAudio \
    -o "$drv_dir/Contents/MacOS/PowerWaveAudio" \
    "$root/driver/VoxCoreAudioDriver.c"

echo "build-release: building arm64 release binaries ($app_name $version)..."
swift build -c release --arch arm64 --scratch-path "$scratch_dir" --product PowerWave
swift build -c release --arch arm64 --scratch-path "$scratch_dir" --product powerwave-mcp

bin_dir="$(swift build -c release --arch arm64 --scratch-path "$scratch_dir" --show-bin-path)"
[ -x "$bin_dir/PowerWave" ] || die "missing built PowerWave binary at $bin_dir/PowerWave"
[ -x "$bin_dir/powerwave-mcp" ] || die "missing built powerwave-mcp binary at $bin_dir/powerwave-mcp"

sparkle_fw="$(find "$bin_dir" "$scratch_dir/artifacts" -maxdepth 6 -name "Sparkle.framework" -type d 2>/dev/null | grep -E "macos-arm64|Release|release|Sparkle.framework$" | while read -r cand; do
    [ -e "$cand/Versions/B/Sparkle" ] && echo "$cand" && break
done || true)"
if [ -z "$sparkle_fw" ] && [ -d "$HOME/agent-work/cache/riff/Sparkle-2.11.0/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" ]; then
    sparkle_fw="$HOME/agent-work/cache/riff/Sparkle-2.11.0/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
fi
[ -n "$sparkle_fw" ] && [ -d "$sparkle_fw" ] || die "could not locate Sparkle.framework"

cp "$bin_dir/PowerWave" "$app/Contents/MacOS/PowerWave"
cp "$bin_dir/powerwave-mcp" "$app/Contents/MacOS/powerwave-mcp"
ditto "$sparkle_fw" "$app/Contents/Frameworks/Sparkle.framework"
ditto "$drv_dir" "$app/Contents/Resources/PowerWaveAudio.driver"

resource_bundle="$bin_dir/VoxCore_VoxCoreCore.bundle"
[ -d "$resource_bundle" ] || die "missing SwiftPM resource bundle at $resource_bundle"
ditto "$resource_bundle" "$app/Contents/Resources/VoxCore_VoxCoreCore.bundle"

if [ -d "$root/freedeck-plugin/com.kitze.voxcore.sdPlugin" ]; then
    ditto "$root/freedeck-plugin/com.kitze.voxcore.sdPlugin" "$app/Contents/Resources/com.kitze.voxcore.sdPlugin"
fi

if [ -f "$root/Assets/app-icon.png" ]; then
    command -v iconutil >/dev/null || die "missing tool: iconutil"
    command -v sips >/dev/null || die "missing tool: sips"
    echo "build-release: generating AppIcon.icns..."
    iconset="$work/AppIcon.iconset"
    mkdir -p "$iconset"
    for sz in 16 32 128 256 512; do
        sz2=$((sz * 2))
        sips -s format png -z "$sz" "$sz" "$root/Assets/app-icon.png" --out "$iconset/icon_${sz}x${sz}.png" >/dev/null
        sips -s format png -z "$sz2" "$sz2" "$root/Assets/app-icon.png" --out "$iconset/icon_${sz}x${sz}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
    test -s "$app/Contents/Resources/AppIcon.icns" || die "failed to generate AppIcon.icns"
fi

glink_intake_key="${POWERWAVE_GLINK_INTAKE_KEY:-}"
if [ -z "$glink_intake_key" ]; then
    for cand in "$HOME/.config/powerwave-release/glink-intake.key" "$HOME/.local/state/glink-intake/voxcore.key"; do
        if [ -f "$cand" ]; then
            glink_intake_key="$(tr -d '[:space:]' < "$cand")"
            break
        fi
    done
fi

source_commit="$(git rev-parse HEAD 2>/dev/null || echo unknown)"
echo "build-release: writing Info.plist (bundle=$bundle_id, dev=$is_dev, feed=${feed_url:-none}, glink=$( [ -n "$glink_intake_key" ] && echo yes || echo no ))..."
POWERWAVE_GLINK_INTAKE_KEY="$glink_intake_key" python3 - "$app" "$version" "$bundle_id" "$app_name" "$feed_url" "$sparkle_pub" "$source_commit" "$is_dev" <<'PY'
import os, plistlib, sys
from pathlib import Path

app, version, bundle_id, app_name, feed_url, sparkle_pub, source_commit, is_dev = sys.argv[1:]
glink_intake_key = os.environ.get("POWERWAVE_GLINK_INTAKE_KEY", "").strip()

plist = {
    "CFBundleDevelopmentRegion": "en",
    "CFBundleExecutable": "PowerWave",
    "CFBundleIdentifier": bundle_id,
    "CFBundleInfoDictionaryVersion": "6.0",
    "CFBundleName": app_name,
    "CFBundleDisplayName": app_name,
    "CFBundlePackageType": "APPL",
    "CFBundleShortVersionString": version,
    "CFBundleVersion": version,
    "LSMinimumSystemVersion": "15.0",
    "LSArchitecturePriority": ["arm64"],
    "NSHighResolutionCapable": True,
    "NSMicrophoneUsageDescription": "PowerWave processes your microphone in real time with low-latency studio DSP and Audio Units.",
    "NSAudioCaptureUsageDescription": "PowerWave uses native macOS CoreAudio Process Taps to route per-app audio into Monitor and Stream mixes.",
    "NSAppleEventsUsageDescription": "PowerWave prompts for administrator access only when installing or updating the PowerWaveAudio HAL virtual audio driver.",
    "BuildCommit": source_commit,
}
if Path(app, "Contents/Resources/AppIcon.icns").exists():
    plist["CFBundleIconFile"] = "AppIcon"
    plist["CFBundleIconName"] = "AppIcon"

if is_dev != "1" and feed_url:
    plist["SUFeedURL"] = feed_url
    if sparkle_pub:
        plist["SUPublicEDKey"] = sparkle_pub
    plist["SUEnableAutomaticChecks"] = True
    plist["SUScheduledCheckInterval"] = 3600
    plist["SUAllowsAutomaticUpdates"] = False
    plist["SUAutomaticallyUpdate"] = False
    plist["SUVerifyUpdateBeforeExtraction"] = True

if glink_intake_key:
    plist["GlinkIntakeKey"] = glink_intake_key

Path(app, "Contents/Info.plist").write_bytes(plistlib.dumps(plist))
PY

python3 - "$app" <<'PY'
import subprocess, sys
from pathlib import Path

targets = [
    Path(sys.argv[1], "Contents/MacOS/PowerWave"),
    Path(sys.argv[1], "Contents/MacOS/powerwave-mcp"),
    Path(sys.argv[1], "Contents/Resources/PowerWaveAudio.driver/Contents/MacOS/PowerWaveAudio"),
]
for p in targets:
    archs = subprocess.check_output(["lipo", "-archs", str(p)], text=True).strip()
    assert archs == "arm64", (p, archs)
    lines = subprocess.check_output(["otool", "-L", str(p)], text=True).splitlines()[1:]
    install_id = subprocess.check_output(["otool", "-D", str(p)], text=True).splitlines()
    self_id = install_id[1].strip() if len(install_id) > 1 else ""
    for line in lines:
        dep = line.strip().split(" (", 1)[0]
        if self_id and dep == self_id:
            continue
        assert dep.startswith(("/System/Library/", "/usr/lib/", "@rpath/", "@loader_path/", "@executable_path/")), (p, dep)
print("build-release: verified arm64 and clean dylib links")
PY

bundled_driver="$app/Contents/Resources/PowerWaveAudio.driver"
if [ "$ad_hoc" = 1 ]; then
    echo "build-release: ad-hoc signing driver and $app_name.app..."
    codesign --force --deep --sign - "$bundled_driver"
    codesign --force --deep --sign - --entitlements "$root/Scripts/entitlements.plist" "$app"
    codesign --verify --deep --strict --verbose=2 "$bundled_driver"
    codesign --verify --deep --strict --verbose=2 "$app"
else
    sign_args=(--force --sign "$identity" --timestamp --options runtime)
    if [ -n "$keychain" ]; then
        sign_args+=(--keychain "$keychain")
    fi

    echo "build-release: Developer-ID signing Sparkle, PowerWaveAudio.driver, and $app_name.app inside out..."
    sparkle="$app/Contents/Frameworks/Sparkle.framework"
    if [ -d "$sparkle/Versions/B/XPCServices" ]; then
        for xpc in "$sparkle"/Versions/B/XPCServices/*.xpc; do
            [ -d "$xpc" ] && codesign "${sign_args[@]}" "$xpc"
        done
    fi
    [ -e "$sparkle/Versions/B/Autoupdate" ] && codesign "${sign_args[@]}" "$sparkle/Versions/B/Autoupdate"
    [ -d "$sparkle/Versions/B/Updater.app" ] && codesign "${sign_args[@]}" "$sparkle/Versions/B/Updater.app"
    codesign "${sign_args[@]}" "$sparkle"
    codesign "${sign_args[@]}" "$bundled_driver"
    codesign "${sign_args[@]}" "$app/Contents/MacOS/powerwave-mcp"
    codesign "${sign_args[@]}" --entitlements "$root/Scripts/entitlements.plist" "$app"
    codesign --verify --deep --strict --verbose=2 "$bundled_driver"
    codesign --verify --deep --strict --verbose=2 "$app"
fi

notarized=0
if [ "$is_dev" = 0 ] && [ "$ad_hoc" = 0 ] && [ "$skip_notarize" = 0 ] && [ -f "$notary_env" ]; then
    echo "build-release: notarizing $app_name.app..."
    set -a
    # shellcheck disable=SC1090
    source "$notary_env"
    set +a
    ASC_KEY_PATH="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8}"
    [ -f "$ASC_KEY_PATH" ] || die "missing App Store Connect .p8 key at $ASC_KEY_PATH"
    notary_zip="$work/PowerWave-notary.zip"
    notary_json="$work/notary-app.json"
    ditto -c -k --keepParent "$app" "$notary_zip"
    xcrun notarytool submit "$notary_zip" \
        --key "$ASC_KEY_PATH" \
        --key-id "$ASC_KEY_ID" \
        --issuer "$ASC_ISSUER_ID" \
        --wait \
        --output-format json | tee "$notary_json"
    status="$(/usr/bin/plutil -extract status raw -o - "$notary_json")"
    sub_id="$(/usr/bin/plutil -extract id raw -o - "$notary_json")"
    if [ "$status" != "Accepted" ]; then
        xcrun notarytool log "$sub_id" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" || true
        die "notarization rejected $app_name.app: $status"
    fi
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    rm -f "$notary_zip"
    spctl --assess --type execute --verbose=4 "$app"
    notarized=1
else
    echo "build-release: skipping notarization (dev=$is_dev, ad_hoc=$ad_hoc, skip=$skip_notarize)"
fi

artifact_base="PowerWave"
[ "$is_dev" = 1 ] && artifact_base="PowerWave-Dev"
zip_name="${artifact_base}-${version}-mac-arm64.zip"
dmg_name="${artifact_base}-${version}-mac-arm64.dmg"
zip="$out/$zip_name"
dmg="$out/$dmg_name"

echo "build-release: creating $zip_name and $dmg_name..."
ditto -c -k --keepParent "$app" "$zip"

dmg_stage="$work/dmg-stage"
rm -rf "$dmg_stage"
mkdir -p "$dmg_stage"
ditto "$app" "$dmg_stage/${app_name}.app"
ln -s /Applications "$dmg_stage/Applications"
hdiutil create -volname "${app_name} ${version}" -srcfolder "$dmg_stage" -ov -format UDZO "$dmg" >/dev/null

if [ "$ad_hoc" = 0 ]; then
    if [ -n "$keychain" ]; then
        codesign --force --sign "$identity" --keychain "$keychain" --timestamp "$dmg"
    else
        codesign --force --sign "$identity" --timestamp "$dmg"
    fi
    hdiutil verify "$dmg" >/dev/null
    codesign --verify --strict --verbose=2 "$dmg"
fi

if [ "$notarized" = 1 ]; then
    echo "build-release: notarizing $dmg_name..."
    dmg_json="$work/notary-dmg.json"
    xcrun notarytool submit "$dmg" \
        --key "$ASC_KEY_PATH" \
        --key-id "$ASC_KEY_ID" \
        --issuer "$ASC_ISSUER_ID" \
        --wait \
        --output-format json | tee "$dmg_json"
    dmg_status="$(/usr/bin/plutil -extract status raw -o - "$dmg_json")"
    dmg_id="$(/usr/bin/plutil -extract id raw -o - "$dmg_json")"
    if [ "$dmg_status" != "Accepted" ]; then
        xcrun notarytool log "$dmg_id" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" || true
        die "notarization rejected DMG: $dmg_status"
    fi
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
    spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg"
fi

zip_sig=""
if [ "$is_dev" = 0 ] && [ "$ad_hoc" = 0 ] && [ -f "$sparkle_priv" ] && [ -x "$sparkle_bin_dir/sign_update" ]; then
    sig_line="$("$sparkle_bin_dir/sign_update" --ed-key-file "$sparkle_priv" "$zip")"
    signature="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' <<<"$sig_line")"
    [ -n "$signature" ] || die "could not parse sparkle:edSignature from sign_update"
    printf '%s' "$signature" > "${zip}.sig"
    test -s "${zip}.sig"
    zip_sig="${zip}.sig"
fi

(
    cd "$out"
    shasum -a 256 "$zip_name" > "${zip_name}.sha256"
    shasum -a 256 "$dmg_name" > "${dmg_name}.sha256"
    shasum -a 256 "$zip_name" "$dmg_name" > SHA256SUMS
    shasum -a 256 -c SHA256SUMS
)

printf 'version=%s\ndev=%s\napp=%s\nzip=%s\nzip_sig=%s\nzip_sha256=%s\ndmg=%s\ndmg_sha256=%s\nchecksums=%s\nnotarized=%s\ncommit=%s\n' \
    "$version" "$is_dev" "$app" "$zip" "$zip_sig" "${zip}.sha256" "$dmg" "${dmg}.sha256" "$out/SHA256SUMS" "$notarized" "$source_commit" \
    | tee "$out/powerwave.env"
