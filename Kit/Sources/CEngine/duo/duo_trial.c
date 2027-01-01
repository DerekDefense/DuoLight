// The receiving end of DuoShine's network test. It sends bursts of packets as large as a stream's, and this counts what arrives: for each
// burst how many came, when the first and the last, and which blocks of a frame they would be. The socket is the same as a stream's picture
// gets. One thread does everything, and neither allocates nor locks for a packet: 2,400 Mbps are 200,000 packets a second.
#include "Limelight-internal.h"
#include "duo.h"
#include <ifaddrs.h>
#include <net/if.h>
#include <netdb.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

// As many bursts as the longest step has at the fastest screen: 15 s at 480 a second.
#define MOST_BURSTS 7200
#define HELLO 48
#define HEADER 32
// How often a hello goes out, and how long after the last packet a step counts as over, in milliseconds.
#define HELLO_EVERY 100
#define QUIET_END 300
#define SAMPLES 128

struct duo_trial {
    SOCKET s;
    // Not connected to it: a PC with two network cards may answer from another of its addresses.
    struct sockaddr_storage pc;
    SOCKADDR_LEN pc_length;
    pthread_t thread;
    char token[32];
    duo_cancel *cancel;
    atomic_bool over, heard;
    int buffer;
    // Set before `asked`, and read by the thread after it.
    int blocks;
    uint32_t milliseconds;
    atomic_uint asked, done;
    // The thread's, and the caller's once `done` says so.
    duo_burst bursts[MOST_BURSTS];
    duo_step step;
};

static uint64_t now_ns(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000000u + (uint64_t)t.tv_nsec;
}

static uint16_t read16(const uint8_t *p) { uint16_t v; memcpy(&v, p, 2); return LE16(v); }
static uint32_t read32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return LE32(v); }
static uint64_t read64(const uint8_t *p) { return (uint64_t)read32(p) | (uint64_t)read32(p + 4) << 32; }

static void say_hello(duo_trial *t, uint32_t number, uint64_t now) {
    uint8_t hello[HELLO] = {'D', 'U', 'O', 'H'};
    number = LE32(number);
    memcpy(hello + 4, &number, 4);
    memcpy(hello + 8, t->token, 32);
    memcpy(hello + 40, &now, 8);        // ours, and comes back as it went
    sendto(t->s, hello, sizeof hello, 0, (struct sockaddr *)&t->pc, t->pc_length);
}

static int by_size(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return (x > y) - (x < y); }

static void *run(void *context) {
    duo_trial *t = context;
#ifdef __APPLE__
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
#endif
    uint8_t packet[2048];
    uint32_t hellos = 0, active = 0, highest_sequence = 0;
    uint64_t next_hello = 0, begun = 0, ended_at = 0;
    double loaded[SAMPLES], quiet = -1;
    int loaded_count = 0;
    bool finished = true;

    while (!atomic_load_explicit(&t->over, memory_order_relaxed) && !duo_is_cancelled(t->cancel)) {
        uint64_t now = now_ns();
        if (now >= next_hello) {
            say_hello(t, ++hellos, now);
            next_hello = now + (uint64_t)HELLO_EVERY * 1000000;
        }
        uint32_t wanted = atomic_load_explicit(&t->asked, memory_order_acquire);
        if (wanted != active) {
            memset(t->bursts, 0, sizeof t->bursts);
            memset(&t->step, 0, sizeof t->step);
            active = wanted, begun = now, ended_at = 0, highest_sequence = 0, loaded_count = 0, finished = false;
        }

        ssize_t n = recv(t->s, packet, sizeof packet, MSG_DONTWAIT);
        now = now_ns();
        duo_step *step = &t->step;
        if (n >= HEADER && !memcmp(packet, "DUOT", 4)) {
            if (finished || read32(packet + 4) != active) continue;
            uint32_t sequence = read32(packet + 8), number = read32(packet + 12);
            uint16_t index = read16(packet + 16), count = read16(packet + 18);
            if (number >= MOST_BURSTS || index >= count) continue;
            duo_burst *burst = &t->bursts[number];
            if (!burst->got) burst->sent = read64(packet + 20), burst->first = now, burst->count = count;
            // The first packet of a burst says best when it was sent. Packets of one batch share a time.
            else if (read64(packet + 20) < burst->sent) burst->sent = read64(packet + 20);
            burst->last = now;
            burst->got++;
            burst->blocks[(uint32_t)index * (uint32_t)t->blocks / count]++;
            if (step->packets && sequence < highest_sequence) step->out_of_order++;
            else highest_sequence = sequence;
            if (!step->packets) step->first = now;
            step->last = now;
            step->packets++;
            if (number >= step->bursts) step->bursts = number + 1;
            continue;
        }
        if (n >= HEADER && !memcmp(packet, "DUOE", 4)) {
            if (finished || read32(packet + 4) != active) continue;
            step->ended = true;
            step->sent_packets = read32(packet + 8);
            step->sent_bursts = read32(packet + 12);
            step->sending = read64(packet + 16);
            if (!ended_at) ended_at = now;
            continue;
        }
        if (n == HELLO && !memcmp(packet, "DUOH", 4) && !memcmp(packet + 8, t->token, 32)) {
            uint64_t sent;
            memcpy(&sent, packet + 40, 8);
            double trip = (double)(now - sent) / 1e6;
            atomic_store(&t->heard, true);
            if (!finished && step->packets && now - step->last < 50000000u) {
                if (loaded_count < SAMPLES) loaded[loaded_count++] = trip;
            } else if (quiet < 0 || trip < quiet) quiet = trip;
            continue;
        }
        if (n >= 0) continue;

        // Nothing waits. Whether the step is over, and then a moment's rest until something comes.
        // Without an end, only once the step's time is over: a network that stands still for a moment in the middle isn't the end.
        if (!finished && ((ended_at && now - ended_at > 20000000u) ||
                          (step->packets && now - step->last > (uint64_t)QUIET_END * 1000000 && now - step->first > (uint64_t)t->milliseconds * 1000000) ||
                          (!step->packets && now - begun > (uint64_t)(t->milliseconds + 6000) * 1000000))) {
            qsort(loaded, (size_t)loaded_count, sizeof loaded[0], by_size);
            step->quiet_ms = quiet;
            step->loaded_ms = loaded_count ? loaded[loaded_count / 2] : -1;
            finished = true;
            atomic_store_explicit(&t->done, active, memory_order_release);
        }
        struct pollfd p = {.fd = t->s, .events = POLLIN};
        poll(&p, 1, 5);
    }
    return NULL;
}

// As the stream's receive buffer: 60 ms of what comes. The system may give less, and is asked for a quarter less each time.
static void make_room(duo_trial *t, int kilobits) {
    int packets = (int)((long long)kilobits * 60 / 8 / 1392);
    int size = (packets > 2048 ? packets : 2048) * (1392 + 16);
    if (size <= t->buffer) return;
    for (int ask = size; ask > t->buffer && ask > 65536; ask -= ask / 4) {
        if (setsockopt(t->s, SOL_SOCKET, SO_RCVBUF, (char *)&ask, sizeof ask) == 0) break;
    }
    t->buffer = size;
    int got = 0;
    SOCKADDR_LEN length = sizeof got;
    if (getsockopt(t->s, SOL_SOCKET, SO_RCVBUF, (char *)&got, &length) == 0) Limelog("Test receive buffer: asked for %d bytes, got %d\n", size, got);
}

duo_trial *duo_trial_open(const char *host, uint16_t port, const char *token, duo_cancel *cancel) {
    if (strlen(token) != 32) return NULL;
    char service[8];
    snprintf(service, sizeof service, "%u", port);
    struct addrinfo hints = {.ai_socktype = SOCK_DGRAM}, *list = NULL;
    if (getaddrinfo(host, service, &hints, &list)) return NULL;
    duo_trial *t = calloc(1, sizeof *t);
    if (!t) { freeaddrinfo(list); return NULL; }
    memcpy(t->token, token, 32);
    t->cancel = cancel;
    t->buffer = 2048 * (1392 + 16);
    t->s = bindUdpSocket(list->ai_family, NULL, 0, t->buffer, SOCK_QOS_TYPE_VIDEO);
    memcpy(&t->pc, list->ai_addr, list->ai_addrlen);
    t->pc_length = (SOCKADDR_LEN)list->ai_addrlen;
    bool ok = t->s != INVALID_SOCKET && !pthread_create(&t->thread, NULL, run, t);
    freeaddrinfo(list);
    if (!ok) {
        if (t->s != INVALID_SOCKET) closeSocket(t->s);
        free(t);
        return NULL;
    }
    return t;
}

bool duo_trial_heard(duo_trial *t, uint32_t timeout_ms) {
    uint64_t until = now_ns() + (uint64_t)timeout_ms * 1000000;
    while (!atomic_load(&t->heard)) {
        if (duo_is_cancelled(t->cancel) || now_ns() > until) return false;
        usleep(5000);
    }
    return true;
}

void duo_trial_begin(duo_trial *t, uint32_t number, int blocks, uint32_t milliseconds, int kilobits) {
    t->blocks = blocks < 1 ? 1 : blocks > 4 ? 4 : blocks;
    t->milliseconds = milliseconds;
    make_room(t, kilobits);
    atomic_store_explicit(&t->asked, number, memory_order_release);
}

bool duo_trial_wait(duo_trial *t, uint32_t number, uint32_t timeout_ms, duo_step *step, const duo_burst **bursts) {
    uint64_t until = now_ns() + (uint64_t)timeout_ms * 1000000;
    while (atomic_load_explicit(&t->done, memory_order_acquire) != number) {
        if (duo_is_cancelled(t->cancel) || now_ns() > until) return false;
        usleep(2000);
    }
    *step = t->step;
    *bursts = t->bursts;
    return true;
}

void duo_trial_close(duo_trial *t) {
    if (!t) return;
    atomic_store(&t->over, true);
    pthread_join(t->thread, NULL);
    closeSocket(t->s);
    free(t);
}

int duo_links(duo_link *list, int room) {
    struct ifaddrs *all = NULL;
    int count = 0;
    if (getifaddrs(&all)) return 0;
    for (struct ifaddrs *a = all; a && count < room; a = a->ifa_next) {
        if (!a->ifa_addr || !(a->ifa_flags & IFF_UP) || a->ifa_flags & IFF_LOOPBACK) continue;
        if (a->ifa_addr->sa_family != AF_INET && a->ifa_addr->sa_family != AF_INET6) continue;
        int known = 0;
        while (known < count && strcmp(list[known].interface, a->ifa_name)) known++;
        if (known < count) continue;
        snprintf(list[count].interface, sizeof list[count].interface, "%s", a->ifa_name);
        list[count].megabits = 0;
#ifdef __APPLE__
        // The speed stands with the card itself, which is listed beside its addresses.
        for (struct ifaddrs *card = all; card; card = card->ifa_next) {
            if (card->ifa_addr && card->ifa_addr->sa_family == AF_LINK && card->ifa_data && !strcmp(card->ifa_name, a->ifa_name)) {
                list[count].megabits = (uint32_t)(((struct if_data *)card->ifa_data)->ifi_baudrate / 1000000);
            }
        }
#elif defined(__linux__)
        char path[64 + sizeof list[count].interface];
        snprintf(path, sizeof path, "/sys/class/net/%s/speed", a->ifa_name);
        FILE *in = fopen(path, "r");
        int speed = 0;
        if (in && fscanf(in, "%d", &speed) == 1 && speed > 0) list[count].megabits = (uint32_t)speed;
        if (in) fclose(in);
#endif
        count++;
    }
    freeifaddrs(all);
    return count;
}
