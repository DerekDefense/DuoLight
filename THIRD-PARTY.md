# Third-party software

DuoLight includes the following software. The full licence texts are in [`App/Licences`](App/Licences) and in the app under *About this device, Licences*.

| Software | Version | Copyright | Licence | Location |
| --- | --- | --- | --- | --- |
| [moonlight-common-c](https://github.com/moonlight-stream/moonlight-common-c), **modified** | [`b9260364`](https://github.com/moonlight-stream/moonlight-common-c/tree/b9260364ceec3cdf41cd617aab11a7a0bdbdbc6c) | the Moonlight contributors | [GPL-3.0](Kit/Sources/CEngine/engine/LICENSE.txt) with app store permission | `Kit/Sources/CEngine/engine` |
| [ENet](https://github.com/cgutman/enet), Moonlight's version | as in moonlight-common-c | Lee Salzman | [MIT](App/Licences/Licence-ENet.txt) | `Kit/Sources/CEngine/enet` |
| [nanors](https://github.com/sleepybishop/nanors) | as in moonlight-common-c | Joseph Calderon | [MIT](App/Licences/Licence-nanors.txt) | `Kit/Sources/CEngine/nanors` |
| [PyroWave](https://github.com/Themaister/pyrowave), Metal version, **modified** | [`a32b05e0`](https://github.com/Themaister/pyrowave/tree/a32b05e03d70826b19d4d11ff74fe166ed74371b) | Hans-Kristian Arntzen | [MIT](App/Licences/Licence-PyroWave.txt) | `Kit/Sources/PyroWave` |
| [OpenSSL](https://github.com/openssl/openssl/tree/openssl-4.1.1) | 4.1.1 | The OpenSSL Project Authors | [Apache-2.0](App/Licences/Licence-OpenSSL.txt) | `Kit/Binaries` |
| [Opus](https://github.com/xiph/opus/tree/v1.6.1) | 1.6.1 | Xiph.Org and others | [BSD-3-Clause](App/Licences/Licence-Opus.txt) | `Kit/Binaries` |
| [Expat](https://github.com/libexpat/libexpat/tree/R_2_11_0) | 2.11.0 | Thai Open Source Software Center Ltd, Clark Cooper and the Expat maintainers | [MIT](App/Licences/Licence-Expat.txt) | `Kit/Binaries` |

OpenSSL, Opus and Expat are the builds that Moonlight publishes for its own iOS app, from [moonlight-mobile-deps v4](https://github.com/moonlight-stream/moonlight-mobile-deps/tree/v4), which also contains the scripts that build them.

## Changes to moonlight-common-c

Made on 24 and 28 December 2026 and marked with `DuoLight` in the source:

| File | Change |
| --- | --- |
| `VideoFormats.c`, `SdpGenerator.c`, `VideoDepacketizer.c` | PyroWave can be negotiated and received |
| `VideoStream.c` | the receive buffer grows with the bitrate, also while the stream runs |
| `VideoStream.c`, `AudioStream.c`, `ControlStream.c`, `Limelight-internal.h` | a running stream can go over to another network interface. What does it is in `duo/duo_move.c` |
| `ControlStream.c`, `InputStream.c`, `AudioStream.c`, `VideoStream.c` | errors of the sockets don't end the stream while its way to the PC is gone and another one may still come |
| `VideoStream.c` | the room that the system gives the receive buffer is written to the log |
| `RtpVideoQueue.c` | video packets repaired by error correction are counted |

## Changes to PyroWave

Made on 27 December 2026 and marked with `DuoLight` in the source:

| File | Change |
| --- | --- |
| `pyrowave_common.mm`, `pyrowave_common.hpp`, `pyrowave_metal.h` | the decoder can let Metal compress its working memory, without loss. Off unless the app asks for it (`pyrowave_device_set_compressed_wavelets`) |
| `pyrowave_bitstream.cpp` | a frame with a block that is shorter than what it holds is refused. Such a frame could keep the reader busy for ever |
| `pyrowave_common.mm` | the decoder can be tried on graphics chips that don't name their family, for checks on a simulator (`PYROWAVE_ANY_GPU`) |

The shaders and the format are untouched. *Check decoding speed* compares every pixel with the original way, which a device keeps unless the other is faster there.

Everything else is unmodified. `tools/compare_parts.sh` downloads the originals and compares every file.

## Source code of releases

Each release is built from the tag of the same name in this repository, which contains the complete source of DuoLight and the modified engine. The sources of the libraries are linked in the table above.

## Not included in the app

[Moonlight for iOS](https://github.com/moonlight-stream/moonlight-ios) and [Sunshine](https://github.com/LizardByte/Sunshine) (both GPL-3.0) served as references for the pairing and launch protocol. The automated tests use [duoctl](https://github.com/skarol/duoctl) (MIT) to fold the simulator.

## Trademarks

iPhone, iPad and Xcode are trademarks of Apple Inc. PlayStation and DualSense are trademarks of Sony Interactive Entertainment. Steam and SteamOS are trademarks of Valve Corporation. DuoLight is not affiliated with any of them.
