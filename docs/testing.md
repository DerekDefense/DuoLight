# Testing on devices

Automated tests run on simulators and test PCs. The points below need real hardware. If you try some of them, please report the results in an [issue](https://github.com/DerekDefense/DuoLight/issues), with the report from **ⓘ, Read the report**.

## Verified so far

| What | How |
| --- | --- |
| Pairing, game list, starting and leaving games, H.264 and HEVC, 2 to 8 audio channels | against Sunshine on a Linux test PC |
| Bitrates up to 935 Mbps received, and recovery from packet loss | on a Linux test PC, with generated frames |
| Changing size, frame rate, bitrate and error correction during a stream | against DuoShine on a Linux test PC |
| PyroWave with 10-bit 4:4:4, and HDR from Gamescope | against DuoShine on a Linux test PC with a software renderer |
| Interface, pairing, playing, folding | on the simulated iPhone Duo and iPad Pro |
| Release builds for real devices | compiled, not run |

## Open: device only

| | Expected |
| --- | --- |
| **ⓘ, Check decoding speed** on each device | PyroWave under 8.3 ms per frame allows 120 fps |
| **Try the picture** on the inner screen | highlights clearly brighter than white, no stutter |
| **Colour, See the difference** | the line moves to fine print, and the 4:4:4 side is sharper |
| Fold and unfold with the rotation lock off | the picture follows and never restarts |
| Sharpness of the inner screen at 100% | one video pixel for each screen pixel |

## Open: with a PC

| | Expected |
| --- | --- |
| Pair with a PC running Sunshine and play | the PC appears by itself, its games are listed |
| Rumble, adaptive triggers, motion, touchpad, lights | as the game supports them |
| Turn **Detail** and read the status strip | the figures follow, and orange values are explained |
| Leave a game, then start another | DuoLight names the running game and asks. **Keep it** changes nothing |
| 5.1 and 7.1 sound, headphones | the channels are in their places |
| **Wake it** with a sleeping PC | the PC wakes. iOS may not allow this |

## Open: with DuoShine on SteamOS

| | Expected |
| --- | --- |
| Play in Gaming Mode on both screens of the Duo | no black bars, also after folding |
| Turn **Detail** and **Sharpness** while something moves | no interruption |
| **Detail, Codec: PyroWave** with **Full colour** | smooth at 120 fps |
| `duoshine screen on`, HDR on in Steam and in the game | the status strip shows HDR |
| Restart the PC afterwards | the TV shows Gaming Mode as before |

DuoShine's own [notes](https://github.com/DerekDefense/DuoShine/blob/main/docs/duoshine.md) cover the PC side.

## Open: external display on iPad

| | Expected |
| --- | --- |
| Connect a 4K 120 Hz HDR display and play | the strip shows 3840×2160, 120 fps, HDR, and the dials stay on the iPad |
