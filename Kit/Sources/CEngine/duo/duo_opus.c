#include "duo.h"
#include <opus/opus_multistream.h>

duo_opus *duo_opus_new(int rate, int channels, int streams, int coupled, const uint8_t *mapping) {
    int error = 0;
    OpusMSDecoder *decoder = opus_multistream_decoder_create(rate, channels, streams, coupled, mapping, &error);
    return error == OPUS_OK ? (duo_opus *)decoder : NULL;
}

int duo_opus_decode(duo_opus *opus, const uint8_t *data, int length, float *pcm, int max_frames) {
    return opus_multistream_decode_float((OpusMSDecoder *)opus, data, length, pcm, max_frames, 0);
}

void duo_opus_free(duo_opus *opus) {
    if (opus) opus_multistream_decoder_destroy((OpusMSDecoder *)opus);
}
