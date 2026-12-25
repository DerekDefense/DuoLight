# Whom do they talk to?

Recorded on GitHub's machines. Everything the whole computer sent and received was written down while the programs were used, each packet with the program it belongs to. How it is done: `tools/traffic/` here, and `scripts/duoshine/record_traffic.sh` in DuoShine. Every new recording has the same table in its run's summary, and the run fails if anything goes anywhere else.

## DuoLight

**On the iPad Pro it talked only to the PC it plays from, and asked the local network where that PC is.** Recorded on 25 December 2026 ([run 51812484046](https://github.com/DerekDefense/DuoLight/actions/runs/51812484046), DuoLight 475b296) on the simulated iPad Pro with iPadOS 27.2: first start, finding the PC, pairing, a game, all six dials, leaving, the report, half a minute in the background and back, and five idle minutes with the app open.

| With whom | For what | Sent | Received |
| --- | --- | --- | --- |
| the PC | asks what it is, and pairs (port 47989) | 19.9 kB | 60.9 kB |
| the PC | games, start, stop, encrypted (47984) | 301.2 kB | 556.6 kB |
| the PC | agrees on picture and sound (48010) | 8.5 kB | 2.9 kB |
| the PC | the picture (47998) | 6.7 kB | 26.7 MB |
| the PC | the sound (48000), which was switched off on this PC | 6.7 kB | 0 |
| the PC | controller and control (47999) | 115.6 kB | 26.3 kB |
| the PC | "nobody listens there any more" (ICMP), when a game ends | 108 B | 108 B |
| everyone on the local network | "Is there a gaming PC here?" | asked by the system for the app | |
| **anyone else** | | **nothing** | **nothing** |

### On the iPhone Duo: all but the last minutes

**From the first start to leaving the game it talked only to the PC.** Recorded on 25 December 2026 ([run 51844757509](https://github.com/DerekDefense/DuoLight/actions/runs/51844757509), DuoLight d6f2d27, which is 1.0.1 but for the words on one button) on the simulated iPhone Duo with iOS 27.1: first start, finding the PC, pairing, a game, all six dials, opening, half folding and closing it while the game ran, leaving, the report. The recorder missed no packet, 85.7 MB of picture came from the PC, and the only 3 packets from elsewhere without a program's name are from before the app was opened, to a name of Apple's that the Mac's own `cloudtelemetryd` had looked up.

The run is marked red, because the script that presses the buttons didn't find the way back out of the report. So half a minute in the background and five idle minutes are missing here. An older recording has them ([run 51804380053](https://github.com/DerekDefense/DuoLight/actions/runs/51804380053)): DuoLight went on asking for the PC and talked to nobody else. That one missed about 4 packets in 100, and four short replies went from the Mac to an address nobody could place (54.69.185.163), without a program's name on them and with nothing that ties them to DuoLight.

The iPad was recorded again in the same run as this one, complete: only the PC.

### More about the iPad's recording

- **In the idle minutes** it asks the PC every four seconds whether it is still there, and nobody else.
- **How the app is told apart from the rest:** a Mac and its simulators talk a lot with Apple by themselves. In the same 13 minutes the simulated iPad's own system received 237 MB and the Mac 128 MB. The Mac writes on nearly every packet which program it belongs to, and the few without could all be traced to theirs, except some that never left the Mac.
- **The recorder works.** A web page opened in the simulator's Safari is in the same recording. No packet was missed while the app was open.
- **What the first recordings found:** while looking for a PC, the system also asked the network's name server, on the app's behalf, whether anybody runs a domain called "local". It was only that one word. The app now asks the local network alone, and the lookup hasn't come up since.
- **The run is marked red,** because the script that presses the buttons thought the app had been closed at the end. Its last picture shows it open, and it went on asking the PC. The script has been mended.
- **What this doesn't cover:** a real iPad or iPhone, sound, a controller, a display on the cable, and *Wake it*, which sends one packet to the local network to wake the PC. The PC here was a Mac with ordinary Sunshine.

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
