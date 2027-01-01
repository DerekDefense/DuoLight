// A running stream that goes on over another way to the PC, as from Wi-Fi to a cable, without a stop.
//
// Picture and sound each get a second socket on the new way, and the old one goes on being read until the PC sends to the new one.
// What is still underway on the old one is read first, so that nothing is lost or comes in the wrong order.
#pragma once
#include "Limelight-internal.h"

typedef struct {
    PLT_MUTEX lock;        // for both sockets: pings leave from another thread than the one that reads
    SOCKET next;           // on the new way, until something arrives there
    atomic_bool isMoving;
    uint64_t arrivedAt;    // when the first came over the new way
    bool isDead;           // the old way can't be read any more
    int pings;
} DUO_MOVE;

void duo_move_begin(DUO_MOVE *move);
void duo_move_end(DUO_MOVE *move);

/// Has `next` take the place of the socket that is read now, as soon as something comes there.
void duo_move_to(DUO_MOVE *move, SOCKET next);

/// Lets the PC know where to send to: from the present socket, and from the next.
void duo_move_ping(DUO_MOVE *move, SOCKET *now, SS_PING *ping, uint16_t port);

/// In place of recvUdpSocket(): what arrives, on whichever way.
int duo_move_receive(DUO_MOVE *move, SOCKET *now, char *buffer, int size, bool useSelect);

/// The way to the PC broke. The app has a moment to go over to another one. False if it doesn't.
bool duo_move_wait(PLT_THREAD *thread, DUO_MOVE *move);

/// The address that the stream uses is gone, and not for long yet: errors of its sockets are no reason to end it.
bool duo_way_forgives(void);
