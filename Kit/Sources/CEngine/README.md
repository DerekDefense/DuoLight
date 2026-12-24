# What is here and where it is from

- `engine/`, `include/Limelight.h`: [moonlight-common-c](https://github.com/moonlight-stream/moonlight-common-c) at `b9260364ceec3cdf41cd617aab11a7a0bdbdbc6c`, GPL version 3. `enet/` and `nanors/` are its own submodules, MIT.
- `duo/`, `include/duo.h`: DuoLight's own.

Changes to the engine are few and marked with "DuoLight" in the code: PyroWave can be negotiated and passed through, the receive buffer grows with the bitrate, and repaired video packets are counted. To update it, copy the new files in and put those back; `git log -p -- engine` shows them.
