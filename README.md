# DuoLight

A game streaming app for iPhone Duo and iPad Pro, with its own Liquid Glass interface. There is no app yet.

- `decoder-test/` is a small app that finds out how much video a device can decode. Its results decide what DuoLight offers.

## Decided so far

- **The code is our own.** VoidLink and other apps are for ideas. None of their code, wording, artwork or layouts goes in here.
- **The streaming engine** will be [moonlight-common-c](https://github.com/moonlight-stream/moonlight-common-c), unchanged, so that its updates keep coming. It is under the GPL, so a licence goes in here before it does.
- **HEVC first.** Bitrate, 4:4:4, HDR and surround sound are wanted. Their limits come from measurements, not guesses.
