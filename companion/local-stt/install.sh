#!/usr/bin/env bash
set -euo pipefail
umask 077

root=${XDG_DATA_HOME:-}
[[ $root == /* ]] || root="$HOME/.local/share"
dest="$root/ovis-world/local-stt"
mkdir -p "$dest"
work=$(mktemp -d "$dest/.build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"

# Pin both inputs. Check before extracting source or exposing model weights.
version=v1.8.4
revision=5359861c739e955e79d9a303bcbc70fb988958b1
curl -qfsSL --proto '=https' --retry 2 -o whisper.tar.gz \
  "https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/$version"
curl -qfsSL --proto '=https' --retry 2 -o ggml-base.bin \
  "https://huggingface.co/ggerganov/whisper.cpp/resolve/$revision/ggml-base.bin"
sha256sum --check <<'HASHES'
b26f30e52c095ccb75da40b168437736605eb280de57381887bf9e2b65f31e66  whisper.tar.gz
60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe  ggml-base.bin
HASHES

mkdir src
tar -xzf whisper.tar.gz -C src --strip-components=1
cmake -S src -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_CURL=OFF
cmake --build build --target whisper-cli --parallel 4
build/bin/whisper-cli --help >/dev/null 2>&1
mv -fT ggml-base.bin "$dest/ggml-base.bin"
mv -fT src/LICENSE "$dest/whisper.cpp.LICENSE"
mv -fT build/bin/whisper-cli "$dest/whisper-cli"
printf 'Installed whisper.cpp %s and multilingual base in %s\n' "$version" "$dest"
