#!/bin/bash
# Baut whisper-cli als einzelnes Programm ohne Homebrew-Bibliotheken nach .whisper/ (einmal, danach fertig).
set -euo pipefail
cd "$(dirname "$0")"; mkdir -p .whisper; cd .whisper
VERSION=v1.9.1
[ -x whisper-cli ] && [ "$(cat version 2>/dev/null)" = "$VERSION-2" ] && exit 0
command -v cmake >/dev/null && CMAKE=cmake || { python3 -m venv venv; venv/bin/pip -q install cmake; CMAKE=$PWD/venv/bin/cmake; }
[ -d quelle ] || git clone -q --depth 1 --branch "$VERSION" https://github.com/ggml-org/whisper.cpp quelle
# NATIVE aus: sonst liefe es nur auf dem Prozessor, auf dem gebaut wurde. Die Arbeit macht ohnehin die Grafikeinheit.
# Die C++-Kopfdateien der Command Line Tools sind auf manchen Macs unvollstaendig, die im SDK nicht.
SDK=$(xcrun --show-sdk-path); rm -rf bau
MAP="-ffile-prefix-map=$PWD/quelle=whisper.cpp"    # sonst steht der Benutzername dessen im Programm, der gebaut hat
"$CMAKE" -S quelle -B bau -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_C_FLAGS="$MAP" -DCMAKE_OBJC_FLAGS="$MAP" -DCMAKE_CXX_FLAGS="$MAP -nostdinc++ -isystem $SDK/usr/include/c++/v1" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_OPENMP=OFF \
  -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 > bau.log
"$CMAKE" --build bau --target whisper-cli -j 6 >> bau.log 2>&1 || { tail -20 bau.log; exit 1; }
cp bau/bin/whisper-cli whisper-cli; strip whisper-cli; echo "$VERSION-2" > version
# Nur Systembibliotheken erlaubt
if otool -L whisper-cli | tail -n +2 | grep -vE "^\s(/usr/lib|/System)"; then echo "haengt an fremden Bibliotheken"; exit 1; fi
