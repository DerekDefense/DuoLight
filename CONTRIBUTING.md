# Contributing

Bug reports, test results from real devices and pull requests are welcome.

## Reporting a problem

[Open an issue](https://github.com/DerekDefense/DuoLight/issues/new/choose) and include:

- the device, its iOS version and the version of DuoLight,
- what runs on the PC: Sunshine or DuoShine, with its version and the operating system,
- the report from **ⓘ, Read the report**. It contains no names, addresses or keys, but read it before sharing.

If the same problem occurs with an official Moonlight client, it probably belongs to Sunshine or Moonlight's engine.

Security problems: see [Security and privacy](docs/security.md#reporting-a-problem).

## Pull requests

- [Development](docs/development.md) explains the structure, how to build and how to test.
- For larger changes, open an issue first.
- Add a test where a mistake would be costly or hard to notice. `swift test` in `Kit` has to pass.
- Keep changes to `Kit/Sources/CEngine/engine` small, mark them with `DuoLight`, and list them in [THIRD-PARTY.md](THIRD-PARTY.md).
- Don't copy code whose licence isn't compatible with GPL-3.0, and name the source of everything that isn't your own.
- Don't commit signing teams, keys or certificates.

Contributions are accepted under the project's [licence](LICENSE), including its additional permission for app stores.
