#!/bin/bash
# Logic tests for AU Rack (arpeggiator, HARP, settings, capture) — no audio, no UI.
# Quiet: one line when all pass, details of any failure. bash test.sh -v: every check.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 Sources/Arpeggiator.swift Sources/CaptureRecorder.swift Sources/DrumMachine.swift Sources/Localization.swift Sources/Loudness.swift Tests/stress.swift Tests/main.swift -o build/aurack-tests
./build/aurack-tests "$@"      # -v: list every check
