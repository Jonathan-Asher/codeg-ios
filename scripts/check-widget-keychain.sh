#!/usr/bin/env bash
#
# scripts/check-widget-keychain.sh: check that a signed Codeg.app's widget
# (PlugIns/AskWidget.appex) may read the app's keychain items: its
# keychain-access-groups must name the app's application identifier, the group
# the app stores in (Persistence/Keychain.swift sets none).
#
# Usage: scripts/check-widget-keychain.sh path/to/Codeg.app
#
# scripts/archive.sh runs it on the exported app before the upload.

set -euo pipefail

app="${1:?usage: $0 path/to/Codeg.app}"

entitlements() { codesign -d --entitlements - --xml "$1" 2>/dev/null; }

group="$(entitlements "$app" | plutil -extract application-identifier raw -o - - || true)"
[[ -n "$group" ]] || { echo "error: no application identifier in $app's signature" >&2; exit 1; }
# With groups of its own the app stores in the first of them.
first="$(entitlements "$app" | plutil -extract keychain-access-groups.0 raw -o - - 2>/dev/null || true)"
if [[ -n "$first" && "$first" != "$group" && "$first" != Could\ not* ]]; then
  echo "error: the app stores its keychain items in $first now, not in $group" >&2
  exit 1
fi
groups="$(entitlements "$app/PlugIns/AskWidget.appex" | plutil -extract keychain-access-groups xml1 -o - - || true)"
grep -qF "<string>$group</string>" <<<"$groups" ||
  { echo "error: the widget can't read the app's keychain group $group: ${groups:-it has none}" >&2; exit 1; }
echo "Widget keychain group OK: $group"
