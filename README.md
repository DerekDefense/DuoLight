<p align="center"><img src="docs/images/icon.png" width="112" alt=""></p>
<h1 align="center">DuoLight</h1>
<p align="center">Play your PC games on iPhone Duo and iPad Pro, and tune the picture while the game runs.</p>
<p align="center">
  <a href="https://github.com/DerekDefense/DuoLight/releases/latest"><img src="https://img.shields.io/github/v/release/DerekDefense/DuoLight" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/iOS%20%7C%20iPadOS-27.1%2B-blue" alt="iOS and iPadOS 27.1 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-GPL--3.0-blue" alt="Licence: GPL-3.0"></a>
</p>

<p align="center">
  <img src="docs/images/ipad-tune.jpg" width="48%" alt="The menu for touch: a panel with sliders beside the game, on an iPad">
  <img src="docs/images/ipad-tune-controller.jpg" width="48%" alt="The menu for a controller: a row at the bottom of the screen">
</p>

<p align="center">
  <img src="docs/images/duo-home-light.jpg" width="32%" alt="The home screen in light mode">
  <img src="docs/images/duo-home-dark.jpg" width="32%" alt="The home screen in dark mode">
  <img src="docs/images/duo-colours-light.jpg" width="32%" alt="Choosing one of six colours">
</p>

DuoLight is a game streaming client for [Sunshine](https://github.com/LizardByte/Sunshine), built on the streaming engine of [Moonlight](https://moonlight-stream.org). Its interface is native, made with Liquid Glass for folding and large screens.

<sub>Screenshots show the built-in sample scene on Apple's simulators.</sub>

## Features

- **Up to 120 fps, HDR and 4:4:4 colour** with HEVC, AV1, H.264 and [PyroWave](https://github.com/Themaister/pyrowave), as far as the device and the PC support them.
- **A menu for fingers and one for controllers:** tap the game for a panel with sliders, or press two buttons for a row that the D-pad controls. Both open the Steam menu and Quick Access of a SteamOS PC. It follows what you use, and each game can have settings of its own.
- **See the difference:** compare the picture before and after a change, side by side in the live game.
- **Figures that explain themselves:** speed and delay over the game in three styles, measured from the video that arrives. If something holds the game back, they say whether it is the PC, the network or the device.
- **A screen made for your device:** with DuoShine on SteamOS, the game gets this device's exact size, speed and HDR brightness while you play, and the TV has the picture again when you leave.
- **HDR at the right brightness:** while a game shows HDR, DuoLight can set the screen to the brightness that HDR is made for. Yours comes back when you leave.
- **Made for iPhone Duo:** fold and unfold in the middle of a game. Half folded, the game is above and the controls, a touchpad or a magnified part of the game are below.
- **Wi-Fi and cable, each with its own codec and bitrate:** plug in a network cable in the middle of a game and the game goes on over it, without a stop. Unplug it and it goes on over Wi-Fi.
- **External displays and docks:** the game moves to the display at its own size, frame rate and HDR, and the device becomes a touchpad and keyboard for the PC, with the menu at hand.
- **Steam's own pictures:** with DuoShine on SteamOS, the home screen shows your games' covers and the wide pictures behind them, as Gaming Mode does.
- **Controllers:** the whole app can be used with a controller. Rumble, adaptive triggers, motion, touchpad and lights are supported.
- **Your colour:** six to choose from, for the app and its icon, each with a light and a dark side.
- **Private:** no accounts, no analytics. DuoLight talks only to your PC. See [Security and privacy](docs/security.md).

## Project status

DuoLight has been used on an iPad Pro with M5, with DuoShine on a SteamOS PC with an AMD graphics card: PyroWave at 120 fps and 800 Mbps over a cable, with a controller and by touch, changing the codec during a game. **It has not been verified on a physical iPhone Duo yet.** On an iPhone 17 Pro, more than about 150 Mbps can stutter. HDR output, surround sound, adaptive triggers and external displays still need testing on real devices. The [device checklist](docs/testing.md) lists what is open. Reports are welcome.

## Requirements

- iPhone or iPad with iOS or iPadOS 27.1 or later. The interface is designed for iPhone Duo and iPad Pro.
- A PC with [Sunshine](https://github.com/LizardByte/Sunshine) or [DuoShine](https://github.com/DerekDefense/DuoShine) on the same network, ideally wired to the router.
- A Mac to install the app. DuoLight isn't on the App Store.

## Installation

**With [DuoLoader](https://github.com/DerekDefense/DuoLoader):** paste `https://github.com/DerekDefense/DuoLight`, choose your devices and press **Install**. New versions are offered there. Any other tool that signs an IPA with your Apple account works too, using `DuoLight.ipa` from the [latest release](https://github.com/DerekDefense/DuoLight/releases/latest).

**From source,** with Xcode 27.1:

1. `git clone https://github.com/DerekDefense/DuoLight` and open `DuoLight.xcodeproj`.
2. Choose your team under *DuoLight, Signing & Capabilities*.
3. Choose your device and press *Run*.

With a free Apple account, allow the app once on the device under *Settings, General, VPN & Device Management*.

## Getting started

1. Open DuoLight and allow access to the local network. PCs running Sunshine or DuoShine appear by themselves. **Add a PC** takes an address.
2. Choose your PC and press **Pair**. Enter the four digits on the PC: in Sunshine's web interface at https://localhost:47990 under *PIN*, or in DuoShine's panel.
3. Choose a game and play. Tap the game, or press both small middle buttons on the controller, to open the menu.

**Try the picture** plays a built-in HDR scene with all the controls, without a PC. The [user guide](docs/guide.md) covers everything else.

## Sunshine or DuoShine?

DuoLight works with standard Sunshine. [DuoShine](https://github.com/DerekDefense/DuoShine) is a version of Sunshine for SteamOS and Windows that adds features for DuoLight:

| | Sunshine | DuoShine |
| --- | --- | --- |
| Pairing, streaming, HDR, 4:4:4, controllers | ✓ | ✓ |
| Games take the shape of the device's screen, also while folding | | ✓ (SteamOS) |
| Change size, frame rate and bitrate without reconnecting | | ✓ |
| HDR from SteamOS's Gaming Mode, as bright as the device can show it | | ✓ |
| A screen made for the device while you play, and the TV back afterwards | | ✓ (SteamOS) |
| PyroWave | | ✓ (SteamOS) |

## Documentation

- [User guide](docs/guide.md)
- [Security and privacy](docs/security.md)
- [Testing on devices](docs/testing.md)
- [Development](docs/development.md) and [contributing](CONTRIBUTING.md)
- [Changelog](CHANGELOG.md)

## Relationship to Moonlight

DuoLight is an independent project. It is not affiliated with or endorsed by Moonlight, and its problems should be reported [here](https://github.com/DerekDefense/DuoLight/issues), not to the Moonlight team.

It uses Moonlight's streaming engine, [moonlight-common-c](https://github.com/moonlight-stream/moonlight-common-c), with small changes, and the libraries Moonlight publishes for its iOS app. The app and its interface are written for DuoLight and share no code with Moonlight's iOS app. For other devices, use the official [Moonlight clients](https://moonlight-stream.org).

## Licence

DuoLight is free software under the [GNU General Public License, version 3](LICENSE), with the same additional permission for app stores as Moonlight. It comes without any warranty.

The software it includes, its licences and the changes made to it are listed in [Third-party software](THIRD-PARTY.md).
