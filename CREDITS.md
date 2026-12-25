# What DuoLight is built on

DuoLight is free software under the GNU General Public License, version 3, with the additional permission to be distributed through an app store that Moonlight's iOS app has ([LICENSE](LICENSE)).

| Part | From | Licence | Where |
| --- | --- | --- | --- |
| The streaming engine | [moonlight-common-c](https://github.com/moonlight-stream/moonlight-common-c) by the Moonlight project | GPL-3.0 | `Kit/Sources/CEngine/engine` |
| ENet | [Moonlight's version](https://github.com/cgutman/enet) of [ENet](http://enet.bespin.org) by Lee Salzman | MIT | `Kit/Sources/CEngine/enet` |
| nanors | [nanors](https://github.com/sleepybishop/nanors) by Joseph Calderon | MIT | `Kit/Sources/CEngine/nanors` |
| PyroWave, Metal version | [PyroWave](https://github.com/Themaister/pyrowave) by Hans-Kristian Arntzen | MIT | `Kit/Sources/PyroWave` |
| OpenSSL, Opus, Expat | the libraries Moonlight's iOS app uses, from [moonlight-mobile-deps](https://github.com/moonlight-stream/moonlight-mobile-deps) | Apache-2.0, BSD-3-Clause, MIT | `Kit/Binaries` |

For the pictures of a folding Duo, GitHub's Macs run [duoctl](https://github.com/skarol/duoctl) (MIT). It is fetched there and isn't part of the app.

How pairing and the first requests to the PC work was learned from [Moonlight for iOS](https://github.com/moonlight-stream/moonlight-ios) and [Sunshine](https://github.com/LizardByte/Sunshine), both GPL-3.0. DuoShine, DuoLight's partner on the PC, is a version of Sunshine.

The sample scene, the icon and everything else here are DuoLight's own. "iPhone", "iPad" and "Xcode" are trademarks of Apple Inc., "PlayStation" and "DualSense" of Sony Interactive Entertainment, "Steam" of Valve Corporation. None of them has anything to do with this project.
