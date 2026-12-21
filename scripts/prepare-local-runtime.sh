#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
resource=GeniferApp/Resources/LocalRuntime/uv
sha=94fee727893cd7a6020fb9167c859f4ac6d8efa03c711dd2cd3b604984c577d7
if [ -x "$resource" ] && [ "$(shasum -a 256 "$resource" | cut -d ' ' -f 1)" = "$sha" ]; then exit 0; fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
curl -fsSL --retry 3 https://github.com/astral-sh/uv/releases/download/0.11.17/uv-aarch64-apple-darwin.tar.gz -o "$work/uv.tar.gz"
(cd "$work" && echo '2a162f6b90ff3691a2f9cae1622e066a3ce592e110f66670cdcc841324b28226  uv.tar.gz' | shasum -a 256 -c -)
tar -xOf "$work/uv.tar.gz" uv-aarch64-apple-darwin/uv > "$work/uv"
(cd "$work" && echo "$sha  uv" | shasum -a 256 -c -)
install -m 755 "$work/uv" "$resource"
