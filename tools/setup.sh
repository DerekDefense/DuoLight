#!/bin/bash
# Prepares a cloud container (Ubuntu 24.04, x86-64, root). Run it once; it skips what is already there.
#   tools/setup.sh           a test PC with ordinary Sunshine and desktop Moonlight, the engine, PyroWave tools
#   tools/setup.sh --swift   also Swift 6.4.4 for Linux (4 GB), to compile and test everything that isn't Apple-only
set -euo pipefail
D=${DUO_TOOLS:-$HOME/.duo}; mkdir -p "$D"; cd "$D"
SUNSHINE=v2026.516.143833 MOONLIGHT=6.2.0 SWIFT=6.4.4-noble

apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq xvfb xdotool imagemagick x11-apps mesa-utils pulseaudio ffmpeg curl git \
	cmake ninja-build g++ libssl-dev mesa-vulkan-drivers vulkan-tools libvulkan-dev glslang-tools >/dev/null

if ! command -v sunshine >/dev/null; then
	curl -sSfL -o sunshine.deb "https://github.com/LizardByte/Sunshine/releases/download/$SUNSHINE/sunshine-ubuntu-24.04-amd64.deb"
	DEBIAN_FRONTEND=noninteractive apt-get install -y -qq ./sunshine.deb >/dev/null
fi

if [[ ! -x moonlight/AppRun ]]; then
	curl -sSfL -o Moonlight.AppImage "https://github.com/moonlight-stream/moonlight-qt/releases/download/v$MOONLIGHT/Moonlight-$MOONLIGHT-x86_64.AppImage"
	chmod +x Moonlight.AppImage && ./Moonlight.AppImage --appimage-extract >/dev/null
	mv squashfs-root moonlight && rm Moonlight.AppImage
fi

if [[ ! -f engine/build/libmoonlight-common-c.a ]]; then
	[[ -d engine ]] || git clone -q --recursive https://github.com/moonlight-stream/moonlight-common-c engine
	cmake -S engine -B engine/build -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF >/dev/null && ninja -C engine/build >/dev/null
fi

if [[ ${1:-} == --swift && ! -x swift/usr/bin/swiftc ]]; then # swift.org is blocked here, Docker's registry isn't
	reg=https://registry-1.docker.io/v2/library/swift
	json() { python3 -Ic "import json, sys; d = json.load(sys.stdin); $1"; }
	auth="Authorization: Bearer $(curl -sSf 'https://auth.docker.io/token?service=registry.docker.io&scope=repository:library/swift:pull' | json 'print(d["token"])')"
	digest=$(curl -sSf -H "$auth" -H 'Accept: application/vnd.oci.image.index.v1+json' "$reg/manifests/$SWIFT" |
		json 'print([m["digest"] for m in d["manifests"] if m["platform"]["architecture"] == "amd64" and m["platform"]["os"] == "linux"][0])')
	layers=$(curl -sSf -H "$auth" -H 'Accept: application/vnd.oci.image.manifest.v1+json' "$reg/manifests/$digest" | json 'print(*(l["digest"] for l in d["layers"]))')
	mkdir -p blobs swift
	for l in $layers; do curl -sSfL -H "$auth" -o "blobs/${l#sha256:}" "$reg/blobs/$l" & done; wait
	for l in $layers; do
		echo "${l#sha256:}  blobs/${l#sha256:}" | sha256sum -c --quiet
		tar -xzf "blobs/${l#sha256:}" -C swift --exclude='dev/*'
	done
	rm -r blobs
fi

echo "ready in $D"
[[ ! -x swift/usr/bin/swiftc ]] || echo "Swift: LD_LIBRARY_PATH=$D/swift/usr/lib/swift/linux $D/swift/usr/bin/swiftc"
