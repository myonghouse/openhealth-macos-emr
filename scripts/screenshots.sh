#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p docs
swift build -j 2
.build/debug/OpenHealthEMR --screens -AppleInterfaceStyle Light -AppleLanguages '(en)' -AppleLocale en_US
.build/debug/OpenHealthEMR --screens --dark -AppleInterfaceStyle Dark -AppleLanguages '(ko)' -AppleLocale ko_KR
