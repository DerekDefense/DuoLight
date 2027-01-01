#!/bin/bash
# Is what DuoLight contains from others really theirs? Fetches Moonlight's engine, its libraries and PyroWave from where they
# are published and compares every file.   tools/compare_parts.sh      Ends with 1 if something differs that shouldn't.
set -eu
kit=$(cd "$(dirname "$0")/../Kit" && pwd) t=$(mktemp -d) wrong=0; trap 'rm -rf "${t:?}"' EXIT; cd "$t"
fetch() { git init -q "$1" && git -C "$1" fetch -q --depth 1 "$2" "$3" && git -C "$1" checkout -q FETCH_HEAD; } # folder, repository, commit
is() { if cmp -s "$1" "$2"; then same=$((same + 1)); else echo "  DIFFERENT: ${2#"$kit/"}"; wrong=1; fi; }

echo "Moonlight's engine"; same=0
fetch engine https://github.com/moonlight-stream/moonlight-common-c b9260364ceec3cdf41cd617aab11a7a0bdbdbc6c
git -C engine submodule update -q --init --recursive --depth 1
c=$kit/Sources/CEngine; is engine/src/Limelight.h "$c/include/Limelight.h"
for f in "$c"/engine/*.[ch]; do
	theirs=engine/src/$(basename "$f")
	if cmp -s "$theirs" "$f"; then same=$((same + 1)); else echo "  changed for DuoLight: $(basename "$f"), $(diff "$theirs" "$f" | grep -c '^>') lines of our own"; diff "$theirs" "$f" | sed -n 's/^>/      /p' | cut -c1-170; fi
done
for part in enet nanors; do while read -r f; do is "engine/$part/${f#"$c/$part/"}" "$f"; done < <(find "$c/$part" -type f); done
echo "  $same files the same"

echo "OpenSSL, Opus and Expat, as Moonlight publishes them for its own iOS app"; same=0
curl -fsSL -o deps.zip https://github.com/moonlight-stream/moonlight-mobile-deps/releases/download/v4/moonlight-apple-deps.zip; unzip -q deps.zip -d deps
for l in Expat:libexpat/libexpat SSL:openssl/libssl Crypto:openssl/libcrypto Opus:opus/libopus; do
	folder=${l#*:}; file=${folder#*/}.a folder=${folder%/*} ours=$kit/Binaries/${l%%:*}.xcframework
	is "deps/$folder/lib/iOS/$file" "$ours/ios-arm64/$file"
	# For simulators theirs holds two processors' halves, and ours only the one that is used.
	python3 -I - "deps/$folder/lib/iOS-Sim/$file" half <<'P'
import struct, sys
d = open(sys.argv[1], "rb").read()
for i in range(struct.unpack(">I", d[4:8])[0]):
    cpu, _, at, size, _ = struct.unpack(">5I", d[8 + i * 20:28 + i * 20])
    if cpu == 0x100000C: open(sys.argv[2], "wb").write(d[at:at + size])
P
	is half "$ours/ios-arm64-simulator/$file"
done
echo "  $same libraries the same"

echo "PyroWave"; same=0
fetch pyrowave https://github.com/Themaister/pyrowave a32b05e03d70826b19d4d11ff74fe166ed74371b
while read -r f; do
	b=$(basename "$f"); theirs=$(find pyrowave/metal pyrowave/LICENSE -name "$b" | head -1)
	case $b in
		pyrowave_common.mm|pyrowave_common.hpp|pyrowave_metal.h|pyrowave_bitstream.cpp) echo "  changed for DuoLight: $b"; diff "$theirs" "$f" | sed -n 's/^[<>]/     &/p' | cut -c1-170 ;;
		*) is "${theirs:-nothing}" "$f" ;;
	esac
done < <(find "$kit/Sources/PyroWave" -type f)
echo "  $same files the same"
exit $wrong
