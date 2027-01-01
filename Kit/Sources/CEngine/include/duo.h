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
#define DUO_HTTP_STRANGER   -4  ///< somebody answered whose key isn't the pinned one
#define DUO_HTTP_BROKEN     -5
#define DUO_HTTP_CANCELLED  -6

/// A flag that lets another thread stop a request that is waiting.
typedef struct duo_cancel duo_cancel;
duo_cancel *duo_cancel_new(void);
void duo_cancel_set(duo_cancel *cancel);
bool duo_is_cancelled(duo_cancel *cancel);
void duo_cancel_free(duo_cancel *cancel);

/// Whether a certificate was made for this key and signed with it. When it was made and until when it counts doesn't matter.
bool duo_has_key(const char *cert_pem, const char *key);

/// One request, blocking. `largest` is the most that an answer may have, in bytes; 0 is 32 MB. HTTPS is used when `pinned_key` is given, and only the server that proves it holds that key
/// is talked to: an identity as LiFetchServerIdentity returns it, so a renewed certificate with the same key is still the same PC. `timeout_ms` 0 waits until cancelled. `target` is the path with its query.
duo_response duo_request(const char *host, uint16_t port, const char *target,
                         const char *pinned_key, const char *client_cert, const char *client_key,
                         const uint8_t *post, size_t post_length, const char *content_type,
                         uint32_t timeout_ms, duo_cancel *cancel, size_t largest);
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

/// How this device gets to a PC: its own address there, and the name of the interface, such as "en0".
typedef struct { char address[64]; char interface[16]; } duo_way;

/// An address that this device has, apart from its own loopback.
typedef struct { char interface[16]; bool is_link_local6; } duo_address;
/// Fills `list` and returns how many there are, or -1 if the system doesn't say.
int duo_addresses(duo_address *list, int room);

/// The way that the system would take now. Sends nothing and doesn't wait, so `host` has to be an address and not a name.
bool duo_find_way(const char *host, duo_way *way);

/// For the running stream: the way it takes, and the one the system would take now. 1 if they differ, 0 if not, -1 if there is none.
int duo_stream_way(duo_way *now, duo_way *next);

/// What tells the running stream from others, and only this device and the PC know. False with a PC that doesn't use it.
bool duo_stream_session(char payload[17]);

/// Has the running stream go over to the way the system would take now. DuoShine has to know of it before. Picture and sound change over
/// once something arrives there.
bool duo_stream_move(void);
bool duo_stream_is_moving(void);

// MARK: The network test

/// An interface with an address, and how fast the system says its link is, in Mbps. 0 where it doesn't say.
typedef struct { char interface[16]; uint32_t megabits; } duo_link;
/// Fills `list` with every interface that has an address, loopback aside, and returns how many there are.
int duo_links(duo_link *list, int room);

/// What came of one burst of packets. Times are in nanoseconds: `sent` by the PC's clock, `first` and `last` by this device's.
typedef struct {
    uint64_t sent, first, last;
    uint16_t count, got;    ///< packets of the burst, as the PC said, and as many as came
    uint16_t blocks[4];     ///< those that came, by the block that each would be in
} duo_burst;

/// What came of one step.
typedef struct {
    uint32_t packets, out_of_order, bursts;     ///< packets that came; `bursts` is the highest burst seen, and one
    bool ended;                                 ///< the PC said what it had sent
    uint32_t sent_packets, sent_bursts;
    uint64_t sending;                           ///< nanoseconds from the first packet to the last, as the PC said
    uint64_t first, last;                       ///< when the first and last packet came here
    double quiet_ms, loaded_ms;                 ///< round trip of a hello while nothing and while the data flows, or -1
} duo_step;

typedef struct duo_trial duo_trial;
/// Opens the socket that the test's packets come to, as a stream's picture has it, and begins to say hello to the PC.
/// Stops by itself once `cancel` is set, which has to live until `duo_trial_close`.
duo_trial *duo_trial_open(const char *host, uint16_t port, const char *token, duo_cancel *cancel);
/// Whether the PC has answered a hello, waiting at most `timeout_ms`.
bool duo_trial_heard(duo_trial *trial, uint32_t timeout_ms);
/// Gets ready for step `number`, from 1 on: before the PC is asked to send it. `blocks`: into how many blocks a frame of a burst's
/// size would be cut. `milliseconds`: how long the step lasts. `kilobits`: what is on the wire, to make room in the socket.
void duo_trial_begin(duo_trial *trial, uint32_t number, int blocks, uint32_t milliseconds, int kilobits);
/// Waits until the step is over. False if it was cancelled, or didn't end in time. The bursts are good until the next step.
bool duo_trial_wait(duo_trial *trial, uint32_t number, uint32_t timeout_ms, duo_step *step, const duo_burst **bursts);
void duo_trial_close(duo_trial *trial);

/// Copies H.264 or HEVC data, swapping start codes for four-byte lengths, as Apple's decoder wants it.
/// `out` needs room for length + length / 3 + 4. Returns the bytes written.
size_t duo_start_codes_to_lengths(const uint8_t *in, size_t length, uint8_t *out);
