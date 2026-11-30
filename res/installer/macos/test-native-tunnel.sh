#!/usr/bin/env bash

set -euo pipefail

repo_root=$(cd "$(dirname "$0")/../../.." && pwd)
test_home=$(mktemp -d "${TMPDIR:-/tmp}/rustdesk2-native.XXXXXX")
pub_cache="${PUB_CACHE:-$HOME/.pub-cache}"
trap 'rm -rf "$test_home"' EXIT

cd "$repo_root/flutter"
HOME="$test_home" PUB_CACHE="$pub_cache" \
  RUSTDESK_TUNNEL_NATIVE_DLL="$repo_root/target/release/liblibrustdesk.dylib" \
  flutter test --no-pub --timeout 60s test/native/tcp_tunnel_listener_test.dart
