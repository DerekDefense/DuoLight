// A deliberately small HTTP client. The PC identifies itself with the key it had while pairing, not with a name
// that an authority vouches for as in a browser, and this way the same code runs in the tests and on the phone.
#include "duo.h"
#include "Limelight.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/tcp.h>
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/rand.h>
#include <openssl/ssl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define LARGEST_BODY (32u << 20)

struct duo_cancel { atomic_bool set; };
duo_cancel *duo_cancel_new(void) { return calloc(1, sizeof(duo_cancel)); }
void duo_cancel_set(duo_cancel *c) { atomic_store(&c->set, true); }
bool duo_is_cancelled(duo_cancel *c) { return c && atomic_load(&c->set); }
void duo_cancel_free(duo_cancel *c) { free(c); }

bool duo_random(uint8_t *bytes, size_t count) { return RAND_bytes(bytes, (int)count) == 1; }

bool duo_wake(const uint8_t mac[6], const char *broadcast) {
    uint8_t packet[102];
    memset(packet, 0xff, 6);
    for (int i = 1; i <= 16; i++) memcpy(packet + i * 6, mac, 6);
    int fd = socket(AF_INET, SOCK_DGRAM, 0), yes = 1;
    if (fd < 0) return false;
    setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &yes, sizeof yes);
    struct sockaddr_in to = {.sin_family = AF_INET, .sin_port = htons(9)};
    bool ok = inet_pton(AF_INET, broadcast, &to.sin_addr) == 1 &&
              sendto(fd, packet, sizeof packet, 0, (struct sockaddr *)&to, sizeof to) == sizeof packet;
    close(fd);
    return ok;
}

typedef struct {
    int fd;
    SSL *ssl;
    int64_t deadline; // 0 is never
    duo_cancel *cancel;
    int error;
} wire;

static int64_t now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static bool wait_for(wire *w, short events) {
    for (;;) {
        if (w->cancel && atomic_load(&w->cancel->set)) { w->error = DUO_HTTP_CANCELLED; return false; }
        int64_t left = w->deadline ? w->deadline - now_ms() : 100;
        if (left <= 0) { w->error = DUO_HTTP_TIMEOUT; return false; }
        struct pollfd p = {.fd = w->fd, .events = events};
        int n = poll(&p, 1, (int)(left < 100 ? left : 100));
        if (n > 0) return true;
        if (n < 0 && errno != EINTR) { w->error = DUO_HTTP_BROKEN; return false; }
    }
}

// Runs an SSL call until it succeeds, waiting as it asks. Returns its value, or 0 at the end or on an error.
static int settle(wire *w, int result) {
    switch (SSL_get_error(w->ssl, result)) {
    case SSL_ERROR_WANT_READ: return wait_for(w, POLLIN) ? -1 : 0;
    case SSL_ERROR_WANT_WRITE: return wait_for(w, POLLOUT) ? -1 : 0;
    case SSL_ERROR_ZERO_RETURN: return 0;
    default: return 0;
    }
}

static bool send_all(wire *w, const uint8_t *data, size_t count) {
    while (count) {
        ssize_t n;
        if (w->ssl) {
            n = SSL_write(w->ssl, data, (int)count);
            if (n <= 0) { if (settle(w, (int)n)) continue; if (!w->error) w->error = DUO_HTTP_BROKEN; return false; }
        } else {
#ifdef MSG_NOSIGNAL
            n = send(w->fd, data, count, MSG_NOSIGNAL);
#else
            n = send(w->fd, data, count, 0);
#endif
            if (n < 0) {
                if ((errno == EAGAIN || errno == EINTR) && wait_for(w, POLLOUT)) continue;
                if (!w->error) w->error = DUO_HTTP_BROKEN;
                return false;
            }
        }
        data += n, count -= (size_t)n;
    }
    return true;
}

static ssize_t receive_some(wire *w, uint8_t *data, size_t count) {
    for (;;) {
        ssize_t n;
        if (w->ssl) {
            n = SSL_read(w->ssl, data, (int)count);
            if (n > 0) return n;
            if (settle(w, (int)n)) continue;
            return w->error ? -1 : 0;
        }
        n = recv(w->fd, data, count, 0);
        if (n >= 0) return n;
        if ((errno == EAGAIN || errno == EINTR) && wait_for(w, POLLIN)) continue;
        if (!w->error) w->error = DUO_HTTP_BROKEN;
        return -1;
    }
}

static bool connect_to(wire *w, const char *host, uint16_t port) {
    char service[8];
    snprintf(service, sizeof service, "%u", port);
    struct addrinfo hints = {.ai_socktype = SOCK_STREAM}, *list = NULL;
    w->error = DUO_HTTP_NO_ROUTE;
    if (getaddrinfo(host, service, &hints, &list)) return false;
    for (struct addrinfo *a = list; a; a = a->ai_next) {
        w->fd = socket(a->ai_family, SOCK_STREAM, 0);
        if (w->fd < 0) continue;
        fcntl(w->fd, F_SETFL, fcntl(w->fd, F_GETFL) | O_NONBLOCK);
        int yes = 1;
        setsockopt(w->fd, IPPROTO_TCP, TCP_NODELAY, &yes, sizeof yes);
#ifdef SO_NOSIGPIPE
        setsockopt(w->fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
#endif
        w->error = 0;
        if (connect(w->fd, a->ai_addr, a->ai_addrlen) == 0) break;
        if (errno == EINPROGRESS && wait_for(w, POLLOUT)) {
            int problem = 0;
            socklen_t size = sizeof problem;
            getsockopt(w->fd, SOL_SOCKET, SO_ERROR, &problem, &size);
            if (!problem) break;
        }
        close(w->fd);
        w->fd = -1;
        if (w->error == DUO_HTTP_CANCELLED) break;
        if (!w->error) w->error = DUO_HTTP_NO_ROUTE;
    }
    freeaddrinfo(list);
    return w->fd >= 0;
}

static X509 *read_cert(const char *pem) {
    BIO *bio = BIO_new_mem_buf(pem, -1);
    X509 *cert = PEM_read_bio_X509(bio, NULL, NULL, NULL);
    BIO_free(bio);
    return cert;
}

bool duo_has_key(const char *cert_pem, const char *key) {
    PSERVER_IDENTITY shown = NULL;
    bool same = LiComputeServerIdentityFromCert(cert_pem, NULL, 0, &shown) == LI_SID_OK && !strcmp(shown->serverId, key);
    LiFreeServerIdentity(shown);
    return same;
}

// By now the handshake has proven that the server holds the key in its certificate.
static bool shows_key(SSL *ssl, const char *key) {
    X509 *cert = SSL_get1_peer_certificate(ssl);
    BIO *bio = BIO_new(BIO_s_mem());
    char *pem = NULL;
    bool same = cert && bio && PEM_write_bio_X509(bio, cert) == 1 && BIO_write(bio, "", 1) == 1 && BIO_get_mem_data(bio, &pem) > 0 && duo_has_key(pem, key);
    BIO_free(bio);
    X509_free(cert);
    return same;
}

static int trust_later(int ok, X509_STORE_CTX *context) { (void)ok; (void)context; return 1; }

static bool secure(wire *w, SSL_CTX **context, const char *pinned, const char *cert_pem, const char *key_pem) {
    w->error = DUO_HTTP_TLS;
    SSL_CTX *ctx = *context = SSL_CTX_new(TLS_client_method());
    if (!ctx) return false;
    SSL_CTX_set_min_proto_version(ctx, TLS1_2_VERSION);
    // The chain means nothing for a certificate the PC signed itself. The comparison below is the check, and it
    // happens before a single byte of ours is sent.
    SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER, trust_later);
    if (cert_pem && key_pem) {
        X509 *cert = read_cert(cert_pem);
        BIO *bio = BIO_new_mem_buf(key_pem, -1);
        EVP_PKEY *key = PEM_read_bio_PrivateKey(bio, NULL, NULL, NULL);
        BIO_free(bio);
        bool ok = cert && key && SSL_CTX_use_certificate(ctx, cert) == 1 && SSL_CTX_use_PrivateKey(ctx, key) == 1;
        X509_free(cert);
        EVP_PKEY_free(key);
        if (!ok) return false;
    }
    w->ssl = SSL_new(ctx);
    if (!w->ssl) return false;
    SSL_set_fd(w->ssl, w->fd);
    w->error = 0;
    for (;;) {
        int n = SSL_connect(w->ssl);
        if (n == 1) break;
        if (settle(w, n)) continue;
        if (!w->error) w->error = DUO_HTTP_TLS;
        return false;
    }
    bool same = shows_key(w->ssl, pinned);
    if (!same) w->error = DUO_HTTP_STRANGER;
    return same;
}

static size_t unchunk(uint8_t *body, size_t length) {
    size_t in = 0, out = 0;
    while (in < length) {
        char *end = NULL;
        size_t size = strtoul((char *)body + in, &end, 16);
        uint8_t *line = memchr(body + in, '\n', length - in);
        if (!line || !size) break;
        in = (size_t)(line - body) + 1;
        if (size > length - in) size = length - in;
        memmove(body + out, body + in, size);
        out += size, in += size + 2;
    }
    return out;
}

duo_response duo_request(const char *host, uint16_t port, const char *target, const char *pinned, const char *cert,
                         const char *key, const uint8_t *post, size_t post_length, const char *content_type,
                         uint32_t timeout_ms, duo_cancel *cancel, size_t largest) {
    wire w = {.fd = -1, .cancel = cancel, .deadline = timeout_ms ? now_ms() + timeout_ms : 0};
    SSL_CTX *context = NULL;
    uint8_t *all = NULL;
    size_t have = 0, room = 0;
    duo_response r = {0};
    if (!largest) largest = LARGEST_BODY;

    if (!connect_to(&w, host, port)) goto done;
    if (pinned && !secure(&w, &context, pinned, cert, key)) goto done;

    size_t size = strlen(target) + strlen(host) + 512;
    char *head = malloc(size);
    bool six = strchr(host, ':') != NULL;
    int n = snprintf(head, size, "%s %s HTTP/1.1\r\nHost: %s%s%s:%u\r\nUser-Agent: DuoLight\r\nConnection: close\r\n",
                     post ? "POST" : "GET", target, six ? "[" : "", host, six ? "]" : "", port);
    if (post) n += snprintf(head + n, size - n, "Content-Type: %s\r\nContent-Length: %zu\r\n", content_type ? content_type : "application/json", post_length);
    n += snprintf(head + n, size - n, "\r\n");
    bool sent = send_all(&w, (uint8_t *)head, (size_t)n) && (!post || send_all(&w, post, post_length));
    free(head);
    if (!sent) goto done;

    size_t body = 0, wanted = SIZE_MAX;
    bool chunked = false;
    for (;;) {
        if (room - have < 16384) {
            room = room ? room * 2 : 65536;
            if (room > largest * 2) { w.error = DUO_HTTP_BROKEN; goto done; }
            uint8_t *more = realloc(all, room + 1);
            if (!more) { w.error = DUO_HTTP_BROKEN; goto done; }
            all = more;
        }
        ssize_t got = receive_some(&w, all + have, room - have);
        if (got < 0) goto done;
        have += (size_t)got;
        all[have] = 0;
        if (!body) {
            char *end = strstr((char *)all, "\r\n\r\n");
            if (end) {
                body = (size_t)(end - (char *)all) + 4;
                end[2] = 0;
                if (sscanf((char *)all, "HTTP/%*s %d", &r.status) != 1) { w.error = DUO_HTTP_BROKEN; goto done; }
                for (char *line = strstr((char *)all, "\r\n"); line && line[2]; line = strstr(line + 2, "\r\n")) {
                    if (!strncasecmp(line + 2, "Content-Length:", 15)) wanted = strtoul(line + 17, NULL, 10);
                    if (!strncasecmp(line + 2, "Transfer-Encoding: chunked", 26)) chunked = true;
                }
            }
        }
        if (body && !chunked && wanted != SIZE_MAX && have - body >= wanted) { have = body + wanted; break; }
        if (!got) {
            if (!body || (wanted != SIZE_MAX && have - body < wanted)) { w.error = DUO_HTTP_BROKEN; errno = ECONNRESET; goto done; } // closed without a whole answer
            break;
        }
    }
    r.length = chunked ? unchunk(all + body, have - body) : have - body;
    memmove(all, all + body, r.length);
    all[r.length] = 0;
    r.body = all, all = NULL;

done:
    if (w.error) {
        r.status = w.error;
        unsigned long problem = ERR_peek_last_error();
        char text[200] = "";
        if (problem) ERR_error_string_n(problem, text, sizeof text);
        else if (errno) snprintf(text, sizeof text, "%s", strerror(errno));
        r.detail = strdup(text);
    }
    ERR_clear_error();
    free(all);
    if (w.ssl) { if (!w.error) SSL_shutdown(w.ssl); SSL_free(w.ssl); }
    SSL_CTX_free(context);
    if (w.fd >= 0) close(w.fd);
    return r;
}

void duo_response_free(duo_response r) { free(r.body); free(r.detail); }
