#include "duo.h"
#include <string.h>

// Finds 00 00 01 at or after `from`, or returns `end`.
static const uint8_t *next_start(const uint8_t *from, const uint8_t *end) {
    for (const uint8_t *p = from + 2; p < end; p++) {
        p = memchr(p, 1, (size_t)(end - p));
        if (!p) return end;
        if (!p[-1] && !p[-2]) return p - 2;
    }
    return end;
}

size_t duo_start_codes_to_lengths(const uint8_t *in, size_t length, uint8_t *out) {
    const uint8_t *end = in + length, *unit = next_start(in, end);
    uint8_t *to = out;
    while (unit < end) {
        const uint8_t *start = unit + 3, *next = next_start(start, end), *stop = next;
        while (stop > start && !stop[-1]) stop--; // zeros here are padding, or half of the next start code
        size_t size = (size_t)(stop - start);
        to[0] = (uint8_t)(size >> 24), to[1] = (uint8_t)(size >> 16), to[2] = (uint8_t)(size >> 8), to[3] = (uint8_t)size;
        memcpy(to + 4, start, size);
        to += 4 + size;
        unit = next;
    }
    return (size_t)(to - out);
}
