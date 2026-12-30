#!/usr/bin/env bash
# Usage: scripts/check.sh [--benchmark] [<module>...]
# Checks the given modules (default: every folder with a flowmodule.json) as CI does: what scripts/generate.py writes is
# current, the tests pass with and without Metal's validation, and `flow-module` builds, verifies, and tests the module.
# FLOW_SDK=<Flow checkout>/Packages/ModuleSDK builds against that checkout's SDK, with its flow-module, built into
# .build/tools when its sources changed; unset, against the released SDK with the flow-module in PATH.
# What the machine cannot run (no Metal 4 GPU, no goldens/) is skipped and listed at the end.
# --benchmark only runs the modules' BenchmarkTests, which print the GPU time per frame and the scratch memory; the checks skip them.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

benchmark=
if [[ ${1:-} == --benchmark ]]; then benchmark=1; shift; fi
modules=("$@")
if ((${#modules[@]} == 0)); then
    for manifest in */flowmodule.json; do modules+=("${manifest%/*}"); done
fi
for module in "${modules[@]}"; do
    [[ -f $module/flowmodule.json ]] || { echo "check: no $module/flowmodule.json" >&2; exit 2; }
done

# What the tools of the Flow checkout $1 are built from, uncommitted changes too.
tools_stamp() {
    local sources=(Packages/Core Packages/ModuleSDK Packages/ModuleTools Modules/External Modules/Metal SDK)
    {
        for source in "${sources[@]}"; do git -C "$1" rev-parse "HEAD:$source"; done
        git -C "$1" diff HEAD -- "${sources[@]}"
        (cd "$1" && git ls-files -z --others --exclude-standard -- "${sources[@]}" | xargs -0 shasum)
        swift --version 2>/dev/null
    } | shasum
}

# flow-module and the runner of `flow-module test`, which it looks for next to itself.
build_tools() {
    local flow="$1" tools="$root/.build/tools" stamp tool package product
    stamp="$(tools_stamp "$flow")"
    if [[ ! -f $tools/stamp || $(<"$tools/stamp") != "$stamp" ]]; then
        rm -rf "$tools"
        mkdir -p "$tools"
        for tool in Packages/ModuleTools:flow-module Modules/External:flow-module-conformance; do
            package="${tool%%:*}" product="${tool#*:}"
            swift build -c release --package-path "$flow/$package" --scratch-path "$root/.build/$product" --product "$product"
            cp "$root/.build/$product/release/$product" "$tools/"
        done
        echo "$stamp" >"$tools/stamp"
    fi
    PATH="$tools:$PATH"
}

if [[ -n ${FLOW_SDK:-} ]]; then
    FLOW_SDK="$(cd "$FLOW_SDK" && pwd)"
    export FLOW_SDK
fi

# Release: the comparisons with mpv take seconds instead of minutes.
swift_test() { swift test -c release -Xswiftc -enable-testing --package-path "$@"; }

if [[ -n $benchmark ]]; then
    for module in "${modules[@]}"; do BENCHMARK=1 swift_test "$module" --filter BenchmarkTests; done
    exit
fi

if [[ -n ${FLOW_SDK:-} ]]; then build_tools "${FLOW_SDK%/Packages/ModuleSDK}"; fi

log="$(mktemp)"
trap 'rm -f "$log"' EXIT

# The module's uncommitted changes and untracked files.
changes() {
    git diff HEAD -- "$1"
    # A new module's symlinks to folders of Shared/ are files to git, but not to shasum.
    git ls-files -z --others --exclude-standard -- "$1" | while IFS= read -r -d '' file; do
        if [[ -L $file ]]; then echo "$file -> $(readlink "$file")"; else shasum "$file"; fi
    done
}

for module in "${modules[@]}"; do
    echo "== $module"
    if [[ -f $module/scripts/generate.py ]]; then
        before="$(changes "$module")"
        PYTHONDONTWRITEBYTECODE=1 python3 "$module/scripts/generate.py"
        [[ $(changes "$module") == "$before" ]] || { echo "check: $module/scripts/generate.py changed its output; commit it" >&2; exit 1; }
    fi
    MTL_DEBUG_LAYER=1 MTL_SHADER_VALIDATION=1 swift_test "$module"
    (
        swift_test "$module"
        cd "$module"
        flow-module build
        flow-module verify
        flow-module test
    ) 2>&1 | tee -a "$log"
done

echo "== All checks passed"
if (($# > 0)) && [[ -n $(git status --porcelain -- Shared) ]]; then
    echo "Shared/ has changes, which every module builds: run scripts/check.sh without arguments too"
fi
# Swift Testing's and flow-module test's lines.
if skipped="$(grep -E '^(➜ .* skipped|skip )' "$log" | sort -u)"; then
    printf 'Skipped here:\n%s\n' "$skipped"
fi
