// Gives PyroWave's reader whole and damaged frames. It has to take the one kind, refuse the other, and always come to an end.
//   c++ -std=c++17 tools/try_frames.cpp Kit/Sources/PyroWave/pyrowave_bitstream.cpp -o try_frames && ./try_frames 2>/dev/null
#include "../Kit/Sources/PyroWave/pyrowave_bitstream.hpp"
#include <algorithm>
#include <cstdio>
#include <unistd.h>
using namespace PyroWave;
using Bytes = std::vector<uint8_t>;

static BlockLayout layout;
static int wrong;

template <typename T> static void add(Bytes &to, const T &what) {
	auto *p = reinterpret_cast<const uint8_t *>(&what);
	to.insert(to.end(), p, p + sizeof(what));
}

// A block with two parts of 8x8. Together they need 8 + 6 + 18 bytes, and then 2 for the signs.
static void add_block(Bytes &to, int sequence, int index, int words) {
	BitstreamHeader h = {};
	h.ballot = 0b101, h.payload_words = words, h.sequence = sequence, h.quant_code = 9, h.block_index = index;
	add(to, h);
	const size_t end = to.size() + 9 * sizeof(uint32_t) - sizeof(h);
	add(to, uint16_t(0b01)), add(to, uint16_t(0b01));
	to.push_back(1), to.push_back(1);
	to.resize(end, 0x5a);
}

static Bytes frame(int sequence, int blocks) {
	Bytes f;
	BitstreamSequenceHeader s = {};
	s.width_minus_1 = layout.width - 1, s.height_minus_1 = layout.height - 1, s.sequence = sequence, s.extended = 1;
	s.total_blocks = blocks, s.chroma_resolution = CHROMA_RESOLUTION_444;
	add(f, s);
	for (int i = 0; i < blocks; i++) add_block(f, sequence, i, 9);
	return f;
}

static void check(const char *what, bool right) {
	if (!right) printf("  WRONG: %s\n", what), wrong++;
}

int main() {
	alarm(20);   // a reader that never comes to an end is ended by this
	layout.init(1280, 720, ChromaSubsampling::Chroma444);
	BitstreamParser reader;
	reader.init(&layout);
	const int blocks = 40;

	for (int i = 0; i < 20; i++) {
		auto f = frame(i & 7, blocks);
		check("a whole frame is taken", reader.push_packet(f.data(), f.size()) && reader.decode_is_ready(false));
		reader.mark_frame_decoded();
	}
	for (int sequence = 0; sequence < 8; sequence++) {
		const auto good = frame(sequence, blocks);
		for (size_t at = 8; at < good.size(); at += 4) {
			auto f = good;
			std::fill(f.begin() + at, f.end(), 0);
			reader.clear();
			reader.push_packet(f.data(), f.size());
			// Only the first number makes zeros look like a block that is here already.
			if (sequence == 0 && at < good.size() - 36) check("a frame that ends in zeros is refused", !reader.push_packet(f.data(), f.size()));
		}
	}
	for (int words : {0, 1, 2, 3, 7}) {
		auto f = frame(0, 3);
		add_block(f, 0, 1, words), add_block(f, 0, 2, 9);
		reader.clear();
		check("a block that is too short is refused, also when it is here already", !reader.push_packet(f.data(), f.size()));
	}
	printf(wrong ? "%d things are wrong\n" : "all right\n", wrong);
	return wrong != 0;
}
