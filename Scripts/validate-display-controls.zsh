#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
out="$PWD/build/local/display-tests"
module_dir="$PWD/build/local/modules"
sdk="/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk"
[[ -d "$sdk" ]] || sdk="$(xcrun --show-sdk-path)"
mkdir -p "$out"
[[ -f "$module_dir/libObservationToken.dylib" ]] || { print -u2 '先运行 Scripts/LocalBuild --compile-only'; exit 1; }
function run_display_test() {
    local name=$1
    shift
    swiftc -swift-version 5 -sdk "$sdk" -target arm64-apple-macosx12.0 \
        -module-cache-path "$PWD/build/local/module-cache" \
        "$@" "LocalTests/${name}Tests.swift" -o "$out/$name"
    "$out/$name"
}
# Tests use synthetic data only. No event tap or hardware changes.
run_display_test DisplayLevel LinearMouse/DisplayControl/DisplayLevels.swift LinearMouse/DefaultsKeys.swift \
    -I "$module_dir" -L "$module_dir" -lDefaults -Xlinker -rpath -Xlinker "$module_dir"
run_display_test MonitorKeys LinearMouse/DisplayControl/MonitorKeys.swift \
    LinearMouse/EventTap/{EventTap,EventTapRecovery}.swift \
    -I "$module_dir" -L "$module_dir" -lObservationToken -Xlinker -rpath -Xlinker "$module_dir" \
    -import-objc-header LinearMouse/LinearMouse-Bridging-Header.h
run_display_test OutputAudio LinearMouse/DisplayControl/{ExternalMonitor,OutputAudio}.swift
run_display_test ExternalMonitor LinearMouse/DisplayControl/ExternalMonitor.swift
run_display_test MonitorHardware LinearMouse/DisplayControl/{DisplayLevels,MonitorHardware}.swift
