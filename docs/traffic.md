# Whom do they talk to?

Recorded on GitHub's machines. Everything the whole computer sent and received was written down while the programs were used, each packet with the program it belongs to. How it is done: `tools/traffic/` here, and `scripts/duoshine/record_traffic.sh` in DuoShine. Every new recording has the same table in its run's summary, and the run fails if anything goes anywhere else.

## DuoLight

*Not finished. The recordings on the simulated iPhone Duo and iPad Pro are being made.*

## DuoShine

**It talked only to the device it plays on, and to everyone on the local network to say "a gaming PC is here".** Recorded on 25 December 2026 ([run 51786165739](https://github.com/DerekDefense/DuoShine/actions/runs/51786165739), DuoShine 0847f9e2), with a real Gamescope, on a network with a way out to the internet: before DuoShine started, five idle minutes, pairing, playing, ten folds, and afterwards.

| With whom | For what | Sent | Received |
| --- | --- | --- | --- |
| the device | says what it is, and pairs (port 47989) | 5.1 kB | 4.4 kB |
| the device | games, start, stop, changes, encrypted (47984) | 96.4 kB | 56.7 kB |
| the device | agrees on picture and sound (48010) | 2.0 kB | 5.7 kB |
| the device | the picture (47998) | 14.9 MB | 1.4 kB |
| the device | the sound (48000) | 3.5 MB | 1.4 kB |
| the device | controller and control (47999) | 5.3 kB | 18.3 kB |
| the device | "I'm no longer listening there" (ICMP), when a game ends | 112 B | 2.2 kB |
| everyone on the local network | "a gaming PC is here", sent by the system's own name service (5353) | 1.2 kB | 0 |
| **anyone else** | | **nothing** | **nothing** |

- **In the five idle minutes it sent nothing at all.**
- **The recorder works.** A web page opened on purpose at the end is in the recording. It missed no packets.
- The pretend PC also heard the virtual network's own switch announce its addresses. That is no conversation, and nothing answered.
- **When it does go further:** `duoshine update`, and only when you type it, asks GitHub for the newest version.
- **What this doesn't cover:** Steam, SteamOS and Decky, which have traffic of their own, and a real graphics card. What DuoShine says to its own `duoshine` command inside the PC wasn't counted here.
