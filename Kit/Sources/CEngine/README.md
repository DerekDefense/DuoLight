# What is here and where it is from

- `engine/`, `include/Limelight.h`: [moonlight-common-c](https://github.com/moonlight-stream/moonlight-common-c) at `b9260364ceec3cdf41cd617aab11a7a0bdbdbc6c`, GPL version 3. `enet/` and `nanors/` are its own submodules, MIT.
- `duo/`, `include/duo.h`: DuoLight's own.

The engine is modified. The changes, made on 24 and 28 December 2026, are marked with "DuoLight" in the code and listed in [THIRD-PARTY.md](../../../THIRD-PARTY.md#changes-to-moonlight-common-c). To update the engine, copy the new files in and apply them again; `git log -p -- engine` shows them.
