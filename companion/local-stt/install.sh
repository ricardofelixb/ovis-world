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
version=v1.9.6
revision=5359861c739e955e79d9a303bcbc70fb988958b1
curl -qfsSL --proto '=https' --retry 2 -o whisper.tar.gz \
  "https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/$version"
curl -qfsSL --proto '=https' --retry 2 -o ggml-base.bin \
  "https://huggingface.co/ggerganov/whisper.cpp/resolve/$revision/ggml-base.bin"
sha256sum --check <<'HASHES'
7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445  whisper.tar.gz
60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe  ggml-base.bin
HASHES

mkdir src
tar -xzf whisper.tar.gz -C src --strip-components=1

jobs=$(nproc 2>/dev/null || echo 4)
(( jobs > 16 )) && jobs=16

cmake_common=(
  -S src -B build
  -DCMAKE_BUILD_TYPE=Release
  -DBUILD_SHARED_LIBS=OFF
  -DWHISPER_BUILD_TESTS=OFF
  -DWHISPER_BUILD_SERVER=ON
  -DWHISPER_CURL=OFF
)

backend="CPU"
if [[ ${OVIS_STT_CPU_ONLY:-0} != 1 ]] && command -v nvcc >/dev/null 2>&1 \
  && command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
  if cmake "${cmake_common[@]}" -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=native -DGGML_CUDA_GRAPHS=ON \
    && cmake --build build --target whisper-cli whisper-server --parallel "$jobs"; then
    backend="CUDA"
  else
    printf 'CUDA build failed; falling back to CPU build\n' >&2
    rm -rf build
  fi
fi

if [[ $backend == CPU ]]; then
  cmake "${cmake_common[@]}"
  cmake --build build --target whisper-cli whisper-server --parallel "$jobs"
fi

build/bin/whisper-cli --help >/dev/null 2>&1
build/bin/whisper-server --help >/dev/null 2>&1
mv -fT ggml-base.bin "$dest/ggml-base.bin"
mv -fT src/LICENSE "$dest/whisper.cpp.LICENSE"
mv -fT build/bin/whisper-cli "$dest/whisper-cli"
mv -fT build/bin/whisper-server "$dest/whisper-server"
printf 'Installed whisper.cpp %s (%s) and multilingual base in %s\n' "$version" "$backend" "$dest"
