#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
check() {
    local name="$1"
    shift
    swiftc -warnings-as-errors -swift-version 5 App/{ChatInstructions,ChatHistory,ChatLinks}.swift "$@" "Tests/$name.swift" -o "$out/$name"
    "$out/$name"
}
check ChatChecks App/{ChatLibrary,Workspace,ChatSession,ChatResponses,ChatCode,ChatEconomy}.swift
check LibraryChecks App/{ChatLibrary,ChatExport}.swift
check EconomyChecks App/{ChatLibrary,ChatResponses,ChatEconomy}.swift
check FeatureChecks App/ChatFormula.swift Shared/{ChatRoute,ShareInbox}.swift
check SmartChatChecks
check ReleaseChecks App/{ChatLibrary,ChatEconomy,ChatResponses,Workspace,ChatBackup}.swift
check LinkChecks App/{ChatResponses,ChatEconomy}.swift
