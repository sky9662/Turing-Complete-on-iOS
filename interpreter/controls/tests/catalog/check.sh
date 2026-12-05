#!/bin/bash
# Exercise the real bounded catalog before costly converter/framework builds.
# No Keychain, chunk decoder, credential implementation or network is linked.
set -euo pipefail
controls="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$1"
files=()
for name in SteamError SteamProtocol SteamProtoMessages SteamMessageCodec SteamCMSession SteamLog SteamContentAuthorization SteamContentHTTPTransport SteamContentDirectory SteamGameCatalog SteamContentRecovery;do
    files+=("$controls/steam/$name.swift")
done
xcrun --sdk macosx swiftc -target "$(uname -m)-apple-macos14.0" -swift-version 5 -O \
    "${files[@]}" "$controls/tests/catalog/main.swift" -o "$1/catalog-test"
"$1/catalog-test"
