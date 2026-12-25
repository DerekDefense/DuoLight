// What DuoLight needs in C beside Moonlight's engine: logging Swift can receive, requests with a pinned
// certificate, and Opus.
#pragma once
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/// Sends the engine's log lines, already formatted, to `line`.
void duo_set_log(void (*line)(const char *text));

typedef struct {
    int status;          ///< HTTP status, or a DUO_HTTP_ error below
    uint8_t *body;       ///< free with duo_response_free
    size_t length;
    char *detail;        ///< for the log; may be NULL
} duo_response;

#define DUO_HTTP_NO_ROUTE   -1  ///< nobody answered at that address
#define DUO_HTTP_TIMEOUT    -2
#define DUO_HTTP_TLS        -3
#define DUO_HTTP_STRANGER   -4  ///< somebody answered, with whose key isn't the pinned one
#define DUO_HTTP_BROKEN     -5
#define DUO_HTTP_CANCELLED  -6

/// A flag that lets another thread stop a request that is waiting.
typedef struct duo_cancel duo_cancel;
duo_cancel *duo_cancel_new(void);
void duo_cancel_set(duo_cancel *cancel);
void duo_cancel_free(duo_cancel *cancel);

/// Whether a certificate is one its owner signed itself, for this key. When it was made and until when it counts doesn't matter.
bool duo_has_key(const char *cert_pem, const char *key);

/// One request, blocking. HTTPS is used when `pinned_key` is given, and only the server that proves it holds that key
/// is talked to: an identity as LiFetchServerIdentity returns it, so a renewed certificate with the same key is still the same PC. `timeout_ms` 0 waits until cancelled. `target` is the path with its query.
duo_response duo_request(const char *host, uint16_t port, const char *target,
                         const char *pinned_key, const char *client_cert, const char *client_key,
                         const uint8_t *post, size_t post_length, const char *content_type,
                         uint32_t timeout_ms, duo_cancel *cancel);
void duo_response_free(duo_response response);

typedef struct duo_opus duo_opus;
duo_opus *duo_opus_new(int rate, int channels, int streams, int coupled, const uint8_t *mapping);
/// Returns frames per channel, or a negative number. `data` NULL conceals a lost packet.
int duo_opus_decode(duo_opus *opus, const uint8_t *data, int length, float *pcm, int max_frames);
void duo_opus_free(duo_opus *opus);

/// Random bytes fit for keys.
bool duo_random(uint8_t *bytes, size_t count);

/// Sends a Wake-on-LAN packet to the local network's broadcast address.
bool duo_wake(const uint8_t mac[6], const char *broadcast);

/// Copies H.264 or HEVC data, swapping start codes for four-byte lengths, as Apple's decoder wants it.
/// `out` needs room for length + length / 3 + 4. Returns the bytes written.
size_t duo_start_codes_to_lengths(const uint8_t *in, size_t length, uint8_t *out);
