#!/bin/sh
# Builds .build/flow-module/dev.lanstar.anime4k-<version>.flowmodule: Shaders/ into Anime4K.metallib (as the tests'
# plugin does), packed into Contents/Resources/. FLOW_MODULE: the flow-module to use.
set -eu
cd "$(dirname "$0")/.."
rm -rf .build/resources
mkdir -p .build/resources
xcrun metal -std=metal4.0 -Werror -I Shaders/Include -o .build/resources/Anime4K.metallib Shaders/*.metal
"${FLOW_MODULE:-flow-module}" build --resources .build/resources "$@"
