#!/usr/bin/env bash
# Temporary signing keychain on the GitHub Actions macOS runner.
#
#   scripts/ios_signing.sh setup    needs IOS_DIST_P12_BASE64,
#                                   IOS_DIST_P12_PASSWORD, IOS_PROFILE_BASE64
#   scripts/ios_signing.sh cleanup  removes the keychain, certificate, profile
#                                   and API key; safe to run at any point
#
# Never add `set -x` here: it would log the passwords.
set -euo pipefail

: "${RUNNER_TEMP:?}"
dir="$RUNNER_TEMP/signing"
keychain="$dir/release.keychain-db"
tool="$(cd "$(dirname "$0")" && pwd)/release_signing.py"

case "${1:-}" in
  setup)
    : "${IOS_DIST_P12_PASSWORD:?}"
    umask 077
    mkdir -p "$dir"
    keychain_password="$(openssl rand -hex 24)"
    security create-keychain -p "$keychain_password" "$keychain"
    security set-keychain-settings -lut 7200 "$keychain"
    security unlock-keychain -p "$keychain_password" "$keychain"
    python3 "$tool" decode IOS_DIST_P12_BASE64 "$dir/dist.p12"
    security import "$dir/dist.p12" -k "$keychain" -f pkcs12 -P "$IOS_DIST_P12_PASSWORD" \
      -T /usr/bin/codesign -T /usr/bin/security >/dev/null
    rm -f "$dir/dist.p12"
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" >/dev/null
    # Keep the runner's own keychains on the search list after ours.
    existing=()
    while IFS= read -r line; do
      line="${line#*\"}"
      existing+=("${line%\"*}")
    done < <(security list-keychains -d user)
    security list-keychains -d user -s "$keychain" ${existing[@]+"${existing[@]}"}

    # The certificate's name is a person's or company's name, and the logs of a
    # public repository are public: mask it before Xcode can print it.
    identity="$(security find-identity -v -p codesigning "$keychain" |
      sed -n 's/.*"\(Apple Distribution: .*\)"$/\1/p' | head -n 1)"
    [ -n "$identity" ] || { echo "FAIL no valid Apple Distribution identity in the keychain" >&2; exit 1; }
    holder="${identity#Apple Distribution: }"
    echo "::add-mask::$identity"
    echo "::add-mask::$holder"
    echo "::add-mask::${holder% (*}"

    python3 "$tool" install-profile >"$dir/profile-path"
    echo "::add-mask::$(python3 "$tool" profile-name "$(cat "$dir/profile-path")")"
    ;;
  cleanup)
    if [ -f "$keychain" ]; then
      security delete-keychain "$keychain" || true
    fi
    if [ -s "$dir/profile-path" ]; then
      rm -f "$(cat "$dir/profile-path")"
    fi
    rm -rf "$dir" "$RUNNER_TEMP/private_keys" "$RUNNER_TEMP/export_options.plist"
    ;;
  *)
    echo "usage: $0 setup|cleanup" >&2
    exit 2
    ;;
esac
