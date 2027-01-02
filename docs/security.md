# Security and privacy

## In short

- DuoLight has no accounts, no analytics, no advertising and no update check.
- It connects only to PCs on your network that you choose.
- It asks for one permission: access to the local network.
- Releases are built by GitHub from the public source. After version 1.1.0, they are also signed by their maker, with a key that isn't on GitHub, and DuoLoader installs only those.

DuoLight is young, and few people have reviewed its code. The points under [What has not been verified](#what-has-not-been-verified) are open.

## Network traffic

A test on GitHub's Macs uses the app on a simulator, records every packet of the whole machine, and fails if the app contacts anything but the test PC and the local network's device search.

| With whom | Purpose | Port |
| --- | --- | --- |
| the PC | server information and pairing | TCP 47989 |
| the PC | games, start and stop, encrypted | TCP 47984 |
| the PC | stream setup | TCP 48010 |
| the PC | video, audio, control and controller input | UDP 47998, 48000, 47999 |
| the local network | search for PCs (Bonjour, sent by iOS) | UDP 5353 |
| the local network | *Wake it* wakes a sleeping PC, only when pressed: the PC's network card address, by broadcast and as a Bonjour service that exists for 45 seconds and has a random name | UDP 9, 5353 |

| Recording of version 1.0.2 | Result |
| --- | --- |
| iPad Pro simulator: first start, pairing, playing, all dials, leaving, background, idle | nothing else contacted |
| iPhone Duo simulator: the same, and folding during a game | nothing else contacted |

No packet was lost in either recording. The code that talks to the network is in `Kit`, and has not changed since.


On a real device, *Settings, Privacy & Security, App Privacy Report* shows the network activity of every app.

## Pairing and stored data

- Pairing uses Moonlight's protocol with a PIN. A PC is then recognised by its key, and DuoLight sends commands only to a PC that has proven it.
- The device's own key is kept in the Keychain. It is never sent anywhere and can't be moved to another device.
- Paired PCs and settings are stored in the app's folder and are deleted with the app.
- Controller input is always encrypted. DuoLight also asks for picture and sound to be encrypted, which DuoShine and current versions of Sunshine do.
- The report under **ⓘ** contains no names, addresses or keys, and is shared only by you.

## Included software

Every file taken from other projects is compared with the original by `tools/compare_parts.sh`. Apart from the [documented changes](../THIRD-PARTY.md#changes-to-moonlight-common-c), they are identical.

## Verifying a release

DuoLoader does this for you from its version 1.3.0. To do it yourself, for a release after 1.1.0, download `DuoLight.ipa`, `checksums.txt` and `checksums.txt.sig` into one folder. In Terminal, in that folder:

```bash
echo 'DerekDefense ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHJZagaoJl9LbKsp+0wJd/fQgw4AWiXMCn3V6ZIxzC58' >allowed
ssh-keygen -Y verify -f allowed -I DerekDefense -n duo-release -s checksums.txt.sig <checksums.txt
shasum -a 256 -c checksums.txt
```

The first answer has to be *Good "duo-release" signature for DerekDefense*, the second *DuoLight.ipa: OK*. The first line of `checksums.txt` has to name `DerekDefense/DuoLight` and the version. The same key signs [DuoLoader](https://github.com/DerekDefense/DuoLoader) and [DuoShine](https://github.com/DerekDefense/DuoShine).

With [GitHub's CLI](https://cli.github.com), this confirms that a file was built by this repository's release workflow:

```bash
gh attestation verify DuoLight.ipa --repo DerekDefense/DuoLight
```

The IPA is unsigned. The tool that installs it signs it with your own Apple account.

## What has not been verified

- The network traffic of physical devices. All recordings are from simulators, which run the same app on a different system.
- *Wake it*, external displays and audio output were not part of the recordings.

## Fixed issues

| Issue | Fixed in |
| --- | --- |
| While searching for a PC, iOS also asked the network's name server for the domain "local" | 1.0.0 |
| Another game on the PC could be closed without asking, for example when reconnecting | 1.0.1 |
| Name and address of a PC were accepted without proof of its key, so a paired PC could appear to be off | 1.0.1 |

## Uninstalling

Delete the app. The device's key stays in the Keychain, as with every iOS app, and is of no use without it. To remove the device from the PC, open Sunshine's web interface, *Troubleshooting, Unpair Devices*.

## Reporting a problem

Please open an [issue](https://github.com/DerekDefense/DuoLight/issues). For a security problem, don't describe it in public: open an issue that only asks for a private contact.

The PC side is described in [DuoShine's security page](https://github.com/DerekDefense/DuoShine/blob/main/docs/security.md).
