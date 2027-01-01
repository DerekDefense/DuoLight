#include "duo_move.h"
#include "duo.h"

#include <ifaddrs.h>
#include <net/if.h>
#include <netdb.h>

// How long the old way may be silent before it counts as empty, and how long it is read at most once the new one works, in ms.
#define SILENT 15
#define LONGEST 60
// How long a broken way is waited for, in ms. iOS says within a second or two that a cable was pulled.
#define PATIENCE 4000
// How long errors of the sockets are let pass while the address that the stream uses is gone, in ms.
#define GONE 8000

// Since when the address that the stream uses has been gone, or 0.
static atomic_uint_fast64_t goneSince;

void duo_move_begin(DUO_MOVE *move) {
    PltCreateMutex(&move->lock);
    atomic_store(&goneSince, 0);      // a new stream starts with none of an earlier one's waiting
    move->next = INVALID_SOCKET;
    atomic_store(&move->isMoving, false);
    move->arrivedAt = 0;
    move->isDead = false;
    move->pings = 0;
}

void duo_move_end(DUO_MOVE *move) {
    if (move->next != INVALID_SOCKET) closeSocket(move->next);
    move->next = INVALID_SOCKET;
    atomic_store(&move->isMoving, false);
    PltDeleteMutex(&move->lock);
}

void duo_move_to(DUO_MOVE *move, SOCKET next) {
    PltLockMutex(&move->lock);
    SOCKET unused = move->next;
    move->next = next;
    move->arrivedAt = 0;
    atomic_store(&move->isMoving, true);
    PltUnlockMutex(&move->lock);
    if (unused != INVALID_SOCKET) closeSocket(unused);
}

void duo_move_ping(DUO_MOVE *move, SOCKET *now, SS_PING *ping, uint16_t port) {
    char legacy[] = {'P', 'I', 'N', 'G'};
    LC_SOCKADDR to;
    memcpy(&to, &RemoteAddr, sizeof to);
    SET_PORT(&to, port);
    PltLockMutex(&move->lock);
    if (ping->payload[0]) ping->sequenceNumber = BE32(++move->pings);
    const char *data = ping->payload[0] ? (const char *)ping : legacy;
    int size = ping->payload[0] ? sizeof *ping : sizeof legacy;
    sendto(*now, data, size, 0, (struct sockaddr *)&to, AddrLen);
    if (move->next != INVALID_SOCKET) sendto(move->next, data, size, 0, (struct sockaddr *)&to, AddrLen);
    PltUnlockMutex(&move->lock);
}

static bool readable(SOCKET s, int ms) {
    struct pollfd p = {.fd = s, .events = POLLIN};
    return pollSockets(&p, 1, ms) > 0 && p.revents & POLLIN;
}

int duo_move_receive(DUO_MOVE *move, SOCKET *now, char *buffer, int size, bool useSelect) {
    if (!atomic_load_explicit(&move->isMoving, memory_order_acquire)) return recvUdpSocket(*now, buffer, size, useSelect, NULL, NULL);

    // Only this thread takes `next` away, but another may put a newer one in its place.
    PltLockMutex(&move->lock);
    SOCKET next = move->next;
    PltUnlockMutex(&move->lock);

    if (!move->arrivedAt) {
        struct pollfd both[2] = {{.fd = move->isDead ? next : *now, .events = POLLIN}, {.fd = next, .events = POLLIN}};
        if (pollSockets(both, 2, UDP_RECV_POLL_TIMEOUT_MS) <= 0) return 0;
        if (both[1].revents & POLLIN) move->arrivedAt = PltGetMillis();
        else if (both[0].revents & POLLIN) {
            int count = recvUdpSocket(*now, buffer, size, false, NULL, NULL);
            if (count < 0) move->isDead = true;
            return count < 0 ? 0 : count;
        } else {
            move->isDead = true;    // an error, and nothing to read. It would say so again at once
            return 0;
        }
    }
    if (!move->isDead && PltGetMillis() - move->arrivedAt < LONGEST && readable(*now, SILENT)) {
        int count = recvUdpSocket(*now, buffer, size, false, NULL, NULL);
        if (count > 0) return count;
    }

    PltLockMutex(&move->lock);
    SOCKET old = *now;
    *now = move->next;
    move->next = INVALID_SOCKET;
    move->isDead = false;
    move->arrivedAt = 0;
    atomic_store_explicit(&move->isMoving, false, memory_order_release);
    PltUnlockMutex(&move->lock);
    closeSocket(old);
    return recvUdpSocket(*now, buffer, size, useSelect, NULL, NULL);
}

bool duo_move_wait(PLT_THREAD *thread, DUO_MOVE *move) {
    // While the old way is gone there may be no other yet. The socket is tried again then.
    if (!atomic_load(&move->isMoving) && duo_way_forgives()) {
        PltSleepMsInterruptible(thread, 20);
        return true;
    }
    for (int waited = 0; waited < PATIENCE && !PltIsThreadInterrupted(thread); waited += 20) {
        if (atomic_load(&move->isMoving)) return true;
        PltSleepMsInterruptible(thread, 20);
    }
    return atomic_load(&move->isMoving);
}

// MARK: Which way there is

static bool describe(const struct sockaddr *address, duo_way *way) {
    memset(way, 0, sizeof *way);
    socklen_t length = address->sa_family == AF_INET6 ? sizeof(struct sockaddr_in6) : sizeof(struct sockaddr_in);
    if (getnameinfo(address, length, way->address, sizeof way->address, NULL, 0, NI_NUMERICHOST)) return false;
    struct ifaddrs *all = NULL;
    if (getifaddrs(&all)) return false;
    for (struct ifaddrs *a = all; a; a = a->ifa_next) {
        if (!a->ifa_addr || a->ifa_addr->sa_family != address->sa_family || !(a->ifa_flags & IFF_UP)) continue;
        bool same = address->sa_family == AF_INET6
            ? !memcmp(&((struct sockaddr_in6 *)a->ifa_addr)->sin6_addr, &((struct sockaddr_in6 *)address)->sin6_addr, 16)
            : ((struct sockaddr_in *)a->ifa_addr)->sin_addr.s_addr == ((struct sockaddr_in *)address)->sin_addr.s_addr;
        if (same) { snprintf(way->interface, sizeof way->interface, "%s", a->ifa_name); break; }
    }
    freeifaddrs(all);
    return true;
}

bool duo_way_forgives(void) {
    duo_way way;
    if (!describe((struct sockaddr *)&LocalAddr, &way) || way.interface[0]) {
        atomic_store(&goneSince, 0);
        return false;
    }
    uint_fast64_t since = 0, now = PltGetMillis();
    if (atomic_compare_exchange_strong(&goneSince, &since, now)) {
        since = now;
        Limelog("The way to the PC is gone. Waiting for another one\n");
    }
    return now - since < GONE;
}

int duo_addresses(duo_address *list, int room) {
    struct ifaddrs *all = NULL;
    int count = 0;
    if (getifaddrs(&all)) return -1;
    for (struct ifaddrs *a = all; a && count < room; a = a->ifa_next) {
        if (!a->ifa_addr || !(a->ifa_flags & IFF_UP) || !(a->ifa_flags & IFF_RUNNING) || a->ifa_flags & IFF_LOOPBACK) continue;
        if (a->ifa_addr->sa_family != AF_INET && a->ifa_addr->sa_family != AF_INET6) continue;
        snprintf(list[count].interface, sizeof list[count].interface, "%s", a->ifa_name);
        list[count].is_link_local6 = a->ifa_addr->sa_family == AF_INET6 && IN6_IS_ADDR_LINKLOCAL(&((struct sockaddr_in6 *)a->ifa_addr)->sin6_addr);
        count++;
    }
    freeifaddrs(all);
    return count;
}

// Connecting a UDP socket sends nothing. It only has the system choose the way.
static bool way_to(const struct sockaddr *to, socklen_t length, struct sockaddr_storage *from) {
    SOCKET s = socket(to->sa_family, SOCK_DGRAM, 0);
    if (s == INVALID_SOCKET) return false;
    socklen_t room = sizeof *from;
    bool found = !connect(s, to, length) && !getsockname(s, (struct sockaddr *)from, &room);
    closeSocket(s);
    return found;
}

bool duo_find_way(const char *host, duo_way *way) {
    struct addrinfo hints = {.ai_flags = AI_NUMERICHOST, .ai_socktype = SOCK_DGRAM}, *list = NULL;
    struct sockaddr_storage from;
    if (getaddrinfo(host, "47984", &hints, &list)) return false;
    bool found = way_to(list->ai_addr, list->ai_addrlen, &from) && describe((struct sockaddr *)&from, way);
    freeaddrinfo(list);
    return found;
}

int duo_stream_way(duo_way *now, duo_way *next) {
    struct sockaddr_storage from;
    if (!describe((struct sockaddr *)&LocalAddr, now)) return -1;
    // The address is back, or never left: the next loss is waited for from its own start.
    if (now->interface[0]) atomic_store(&goneSince, 0);
    LC_SOCKADDR to;
    memcpy(&to, &RemoteAddr, sizeof to);
    SET_PORT(&to, 47984);
    if (!way_to((struct sockaddr *)&to, AddrLen, &from) || !describe((struct sockaddr *)&from, next)) return -1;
    return !strcmp(now->address, next->address) ? 0 : 1;
}

bool duo_stream_session(char payload[17]) {
    memcpy(payload, VideoPingPayload.payload, 16);
    payload[16] = 0;
    return strlen(payload) == 16;
}

bool duo_stream_move(void) {
    struct sockaddr_storage from, before = LocalAddr;
    LC_SOCKADDR to;
    memcpy(&to, &RemoteAddr, sizeof to);
    SET_PORT(&to, 47984);
    if (!way_to((struct sockaddr *)&to, AddrLen, &from)) return false;
    LocalAddr = from;
    // The control stream needs no word from the PC: ENet goes by what it can read, wherever that comes from.
    if (moveVideoStream() || moveAudioStream() || moveControlStream()) {
        Limelog("Couldn't go over to another way: %d\n", (int)LastSocketError());
        LocalAddr = before;
        return false;
    }
    atomic_store(&goneSince, 0);
    return true;
}

bool duo_stream_is_moving(void) { return isVideoMoving(); }
