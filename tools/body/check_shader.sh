#!/bin/bash
# Checks the body's Metal shader without a Mac. The shader is compiled on the phone, the first
# time a body is drawn, so a mistake in it never fails a build: it shows as flat figures on the
# screen. This reads the shader out of BodyShader.swift and runs it through clang as C++ against
# a small stand-in for Metal's library (ShaderCheck/metal_stdlib): it catches syntax, a name
# that is a Metal type, a wrong number of arguments, a missing member. It is not Metal: what it
# passes can still fail there, but what it fails will.
#   tools/body/check_shader.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
command -v clang++ >/dev/null || source tools/wsl-swift-env.sh
OUT="$(mktemp -d)"
python3 - "$OUT/shader.cpp" <<'PY'
import re
import sys

source = open('Bite/Views/Body/BodyShader.swift', encoding='utf-8').read()
shader = source[source.index('#"""') + 4:source.index('"""#')]
ink = open('Bite/Services/BodyInk.swift', encoding='utf-8').read()


def number(match):
    # The look's numbers are written into the shader from BodyInk: here, any one number will do.
    name = match.group(1)
    found = re.search(r'static let ' + name + r': Float = (-?[0-9.]+)', ink)
    if not found:
        sys.exit(f'the shader reads BodyInk.{name}, which is not a Float constant there')
    return found.group(1)


shader = re.sub(r'\\#\(BodyInk\.(\w+)\)', number, shader)
open(sys.argv[1], 'w', encoding='utf-8').write(shader)
PY
clang++ -std=c++17 -fsyntax-only -Wno-unknown-attributes -Wno-ignored-attributes -I tools/body/ShaderCheck "$OUT/shader.cpp"
echo "the body's shader reads as Metal should"
