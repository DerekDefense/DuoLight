# User guide

Installation and the first steps are in the [README](../README.md#getting-started).

## Controls

Everything works with a controller alone, and by touch. Hints on the screen show the buttons of the controller in use.

| | Controller | Touch |
| --- | --- | --- |
| Open the menu in a game | both small middle buttons together | tap the game |
| Choose and change a setting | left and right, then up and down | use its slider or button |
| Go on to the next group of settings | shoulder buttons | scroll |
| See the difference | X | **See the difference** |
| Move the dividing line, zoom | right stick or D-pad, triggers | drag, two fingers |
| Back to the game | B, or both small middle buttons | tap the game |
| Type on the PC | | **Keyboard** in the menu |
| Show the figures in another style | up and down on **Figures** in the menu | tap the figures, or choose in the menu |
| Open the Steam menu on SteamOS | hold the left middle button | **Steam menu** |
| Open Quick Access on SteamOS | hold the right middle button | **Quick Access** |
| Choose and start a game | left and right, then A | tap it twice, or **Play** |
| The buttons at the top of the home screen | up, then left and right, then A | tap |
| Settings | the right middle button on the home screen. There, up and down choose, left and right change, and the shoulder buttons go from group to group | the gear at the top |
| Close a page, or stop a game from starting | B | **Done**, or **Cancel** |
| Another PC | shoulder buttons on the home screen | its name at the top |
| Leave the game running on the PC | keep both small middle buttons down for a second, or **Leave** in the menu | **Leave** in the menu |
| Close a game on the PC | Y on the home screen | **Close it** |

The two small middle buttons are *View* and *Menu* on an Xbox controller, *Create* and *Options* on a DualSense, and − and + on a Switch controller.

DuoShine on SteamOS hands games to Steam and can't close them. **Stop it here** appears there instead, and the game stays open in Steam.

With DuoShine 1.3.0 or newer on SteamOS, the wide picture that Steam has for the chosen game fills the page behind the covers. Pictures that you chose in Steam yourself come first.

If another game is still running on the PC, DuoLight names it and asks before closing it.

<img src="images/duo-home-light.jpg" width="380" alt="The home screen in light mode"> <img src="images/duo-home-dark.jpg" width="380" alt="The home screen in dark mode">

## Tuning

The menu has two shapes. For touch, it is a panel at the side of the game with everything in one place. For a controller, it is a row at the bottom. The one that suits what was used last appears, and it changes while it is open: pick up the controller, or touch the screen.

What is changed most comes first: bitrate, codec, frame rate, HDR, 4:4:4 and volume. The rest follows in groups: **Connection, Resolution, Motion, Colour, Sound** and **Controller**. The game keeps running behind the menu, and the controller doesn't reach it meanwhile.

Changes belong to the current game, and return the next time. **Use for every game** makes them the rule for all.

**Settings** (the gear on the home screen) has the same settings without a game running, for every game or for the one in front.

What a setting goes by depends on what it is for:

| | Set for |
| --- | --- |
| Bitrate, codec, 4:4:4, loss protection | Wi-Fi and cable, see [below](#wi-fi-and-cable) |
| Resolution, motion, colour, sound | each screen. On an iPhone Duo, the outer screen and half folded follow the inner one until something is changed for them |
| Controller, encryption | everything |

A setting that was changed says what it goes back to, such as **Back to 200 Mbps**. With a controller, X does it in *Settings*. At the end of *Settings* is a list of all games with settings of their own, each with a reset, and **Reset to DuoLight's Settings** for what counts for every game.

- **Bitrate** starts at 150 Mbps on iPhone, and 200 Mbps on iPad and external displays, or 300 Mbps by cable. It goes up to 2,400 Mbps with DuoShine and 780 Mbps with Sunshine. PyroWave needs more than the other codecs, so it has a value of its own, 500 Mbps at first.
- **Resolution**, in the group of the same name, is how many pixels the PC draws. *Automatic* gives every pixel of the screen its own, and no more than 4K on a connected display. On an iPhone Duo that is the inner screen's size, also while it is folded. 4K, 1440p, 1080p and *Own height* set the short side, and the picture keeps the screen's shape. A size above the display's usual mode is used if the display has a mode of exactly that size.
- **Way to the display**, under *Resolution* while a display has the game, is how the picture gets there. iPadOS can enlarge what an app draws and then shrink it to the display's size, which makes fine lines wavy. *Corrected* draws the game so that it comes out right after that. **Correction strength**, below it, goes from softer to sharper: look at small text, and choose the highest step without thin outlines around it. *Take over* asks the system to set the display up for the game alone, and the display may turn black for a moment. iPadOS offers that only to apps that name a camera, which DuoLight does without ever opening it. If that looks wrong, try *Standard*, or *Video*, which hands the game over as a film's pictures. With *Video*, the delay that the figures show for the screen is an estimate. *Straight through* hands over what the PC sends as it is, and DuoLight draws nothing itself: *HDR brightness*, the other looks and the figures over the game don't count, and PyroWave can't be shown this way.
- **The PC's screen**, under *Resolution*, is for SteamOS with DuoShine 1.4.0 or newer. See [below](#the-pcs-screen).
- **Force HDR**, under *HDR* while that is on, sends HDR to a screen for which iPadOS says it has none, as it does for some displays that show it. Off at first. If the picture then looks pale or wrong, turn it off. Televisions keep a picture mode for each input: choose the one for games for this device's input too, with HGiG if there is one, or the television may fit the brightness to its own idea of the picture. The brightness is taken as 1,000 nits unless you set one under *HDR brightness*, as iPadOS doesn't say what such a display reaches.
- **HDR brightness**, under *Colour*, is the brightest that the picture gets. *Automatic* works it out from this device's screen. A lower figure softens the highlights at once, and leaves ordinary white and everything darker as it is. With DuoShine 1.4.0 or newer on SteamOS, games are told as well, and make their picture for it once they start again. If a game asks for a maximum brightness in its own HDR settings, give it the same figure. To find a display's figure, use the test picture *Brightest* in DuoShine's panel, with *HDR brightness* on *Automatic* meanwhile.
- **Accurate brightness**, under *Colour*, sets this device's screen for HDR while a game shows it. HDR is made for a screen on which ordinary white has about 203 nits. A brighter one shows everything too bright and has less left for highlights, and a darker one hides what is in the shadows. DuoLight needs a few seconds to find the place, and one move from the next game on. Your own brightness comes back when you leave, open Control Centre or go to another app. If you move the slider, DuoLight leaves it alone until the game ends, or until you turn the setting off and on. In the menu it says whether the brightness is right now. It can only set the screen of the device itself, not a connected display. In a bright room you may prefer more light than is accurate: then turn it off.
- **Motion** shows frames with a small, steady delay for even movement. *Timing: Soonest* shows them as early as possible instead. *Quick* is as even, and tries to have each one on the screen a refresh sooner. It is on trial.
- **Without a new connection:** size, frame rate, bitrate and error correction with DuoShine, from DuoShine 1.2.2 on also the codec, HDR, 10-bit and 4:4:4, and from 1.4.0 on the PC's screen and the HDR brightness. Otherwise a change needs a new connection, which takes a few seconds. If the PC doesn't answer a change, the game goes on, and DuoLight asks what arrived and sends the newest settings again.
- **Video encryption** is on by default and can be turned off. Controller input is always encrypted.

### Wi-Fi and cable

<img src="images/ipad-settings-wifi.jpg" width="380" alt="Settings for every game on Wi-Fi: HEVC with 200 Mbps"> <img src="images/ipad-settings-game.jpg" width="380" alt="Settings for one game by cable: PyroWave, and 600 Mbps where every other game has 800">

A cable carries far more than Wi-Fi, so both have a codec and a bitrate of their own. A small symbol beside a setting shows which of them it is for.

DuoLight uses the way that iOS takes to the PC. Plug a network adapter or a dock into your device in the middle of a game, and the game goes over to the cable. Unplug it, and the game goes on over Wi-Fi. A short note says which it is now. With DuoShine 1.4.0 or newer the picture doesn't stop. Wi-Fi has to be on for the way back, and both have to lead to the same network as the PC. If the PC can't be reached by the cable, the game stays on Wi-Fi. With no network at all, DuoLight says so and waits for one.

### See the difference

![4:2:0 beside 4:4:4](images/duo-compare.jpg)

A dividing line shows the picture before a change on one side and after it on the other. For 4:4:4 and HDR, the lesser version of the same frame is simulated, so both sides show the same moment. The line moves to the place where the difference is greatest.

### Figures

**Figures**, in the menu, stay on the screen while you play. A tap on them goes from one style to the next. To hide them, choose *Off* in the menu. **Size**, beside the style in the menu and in *Settings*, makes them small, medium or large. They never reach past the screen. Half folded, the line above the dials takes their place.

| | Shows |
| --- | --- |
| **Line** | frames shown per second, delay, bitrate and codec, in one row |
| **Card** | the frame rate of the last half minute as a graph, the delay with the share of the PC, the network and the device, the bitrate, frames lost in the last ten seconds, and the kind of picture |
| **Path** | the same way in three steps: frames that the PC sends, bitrate, and frames shown here, each with its share of the delay |

If something holds the game back for more than a moment, *Line* and *Card* say what it is, in gold. *Path* colours the part where it happens.

- **PC is too busy:** capturing and encoding a frame takes longer than there is time for. Lower the game's graphics settings, the frame rate or the size. PyroWave shares the graphics chip with the game more than HEVC and AV1 do.
- **Wi-Fi drops frames** or **Wi-Fi holds frames up:** lower the bitrate, or move closer to the router. By cable it says *Network*.
- **iPad** or **iPhone is too slow for this:** it can't decode or show frames as fast as they arrive. Choose another codec, a smaller size or a lower frame rate. If it says **too hot**, iOS has slowed the device down until it cools. A lower bitrate or frame rate helps here too, and so does taking it out of its case or off the charger.

They blame nothing when the game itself draws fewer frames than your screen could show. *Card* then says how many it draws.

### The PC's screen

SteamOS draws games for the TV, with its shape, size and HDR. With DuoShine 1.4.0 or newer, the game can have a screen made for your device instead.

1. In DuoShine's panel on the PC, turn on **Let DuoLight change the screen**. Gaming Mode restarts once.
2. Play. The game moves to a screen with the size, speed and HDR of your device, and the TV goes dark.
3. **Leave**, and the TV has the picture again. The game keeps running. Going to another app counts as leaving. If the connection is lost, the PC waits a minute for you to come back. While DuoLight only starts over, the TV stays dark for up to 20 seconds, from DuoShine 1.4.0-beta.13 on.

**The PC's screen**, under *Resolution*, changes this during a game too. *Same as the TV* leaves the PC's screen as it is. The choice belongs to the game and the screen, as all settings do.

### The status strip

While the menu is open and the figures are off, a strip at the top shows what is received and displayed. Orange marks a value that differs from the one requested, and the setting explains why.

## Test your setup

At the top of *Settings* and of **ⓘ**. It measures what your network and this device can really do with your PC. It needs DuoShine 1.4.0-beta.6 or newer and a paired PC, and it can't run while a game is streamed. The screen stays on during a test, and leaving the page or the app stops it. With a controller, up and down choose, left and right change, the shoulder buttons go from part to part, and B stops a test or goes back.

- **Find the best settings** does both of the tests below, over the connection in use, for this screen as it is set. The answer is a codec and a bitrate, such as *By cable: PyroWave, 1600 Mbps*, with what set the limit: the network or this device. **Use for cable** or **Use for Wi-Fi** makes it the rule for that connection, for every game. Without that, nothing changes.
- **Network** has the PC send more and more, and ends with a longer run at what held. Each step shows the share lost, the delay, the jitter (how much longer the worst took than usual) and the longest pause. The last few results of each connection are kept. By Wi-Fi, **Use when Wi-Fi is slow** takes the advised bitrate for that setting.
- **Decoder** has the PC make a short clip with the codec, resolution, frame rate, bitrate and colour that you choose, and decodes it again and again, without showing it. It says whether this device holds the frame rate and with how much to spare, or about how fast it is. *1 minute, for heat* shows whether it gets slower when warm. **Find the most** looks for the largest bitrate of PyroWave with the rest as it is.
- **Wi-Fi's speed** is the rate at which the device is linked to the router. DuoLight can't read it, but the Shortcuts app can, and the page says how to set that up once. A rate that points to an 80 MHz channel is mentioned when a game starts, once until DuoLight is started again. That is a guess from the rate and the signal.

**During a game by Wi-Fi,** DuoLight watches for frames that are lost or late. If Wi-Fi carries clearly less than it did, a note offers a lower bitrate for a few seconds: tap it, or with a controller open the menu, where it is the first in the row. The game is held to it until it ends, you choose to go back, you change the bitrate, or a cable takes over. No setting is changed. **When Wi-Fi is slow**, among the connection's settings, chooses what is offered: half of the bitrate, or a figure of your own.

## Colour and icon

The palette at the top of the home screen offers six colours. The page changes at once, and the icon on the Home Screen changes when you are done.

<img src="images/duo-colours-light.jpg" width="380" alt="Choosing one of the six colours, in light mode"> <img src="images/duo-colours-dark.jpg" width="380" alt="The same in dark mode">

Each colour has a light and a dark side, and follows the device's appearance. A game with a picture of its own colours the page instead. Over a running game, everything stays dark glass.

If DuoLoader gave DuoLight another icon, that one stays.

## iPhone Duo

<img src="images/duo-table.jpg" width="400" alt="Half folded: the game above, the dials below"> <img src="images/duo-lens.jpg" width="400" alt="Half folded: the game above, a magnified map below">

A game continues when the device is folded or unfolded. The PC goes on sending the same picture, made for the inner screen, and the device fits it to the screen in use, with thin bars at the sides when folded. The outer screen and half folded have the inner screen's settings. What is changed there counts for them alone, and can make the PC change the picture when folding.

Half folded, the game is on the upper half. The lower half holds six dials with the same settings, a touchpad for the PC's pointer, or the **lens**, which magnifies a part of the game, such as the map. The lens remembers its place in each game.

## External displays and docks

<img src="images/ipad-display.jpg" width="400" alt="The iPad while a display has the game, with the menu open">

Connect a display by USB-C, before a game or in the middle of it, and the game moves to it, at the display's size (4K where it has it), frame rate and HDR. The display has everything that belongs to the game: the picture, the figures, the notes, and with a controller the row of settings, all made larger for a seat further away. Unplug it, and the game is back on the device. *Settings* outside a game opens on *Big display* while one is connected. Outside a game the display belongs to iOS: it shows the same as an iPhone, and on many iPads a desktop of its own.

The device shows no game meanwhile. It is nearly dark:

- **The whole page is a touchpad** for the PC's pointer. Drag to move it, tap to click, tap with two fingers for a right click, drag with two fingers to scroll. Rest a finger and then drag to hold the button.
- **At the bottom** are *Menu*, *Keyboard*, *Steam menu*, *Quick Access* and *Leave*. *Menu* opens the panel with all settings on the device; a tap beside it closes it. With **See the difference**, the two versions are on the display and the buttons on the device, where a finger can also drag the line.

**If the display keeps the iPad's desktop** while a game runs, move DuoLight's window to it and make it as large as the display. The game then takes the display's size, speed and HDR too, and the menu is on the display.

**A dock** with power, network and display does all of it with one cable: the game moves to the display and over to the network cable, each as soon as iOS reports it. Sound goes to the display. For 5.1 and 7.1 see *Speakers* and *Force surround*, under *Sound*. If a display shows HDR but DuoLight says the screen can't, see *Force HDR* under [Tuning](#tuning).

## Typing on the PC

**Keyboard**, in the menu for fingers and on the page beside an external display, brings the system's keyboard. What a US keyboard has is sent as key presses, which games understand, and everything else as text. Above the keyboard are Esc, Tab, Ctrl, Alt, Shift, the four arrows, Del and a key that closes it. Ctrl, Alt and Shift stay on for the next key when tapped. No key stays held on the PC, and what you type is kept nowhere. Over a game, the picture stays where it is.

## Troubleshooting

- **The PC doesn't appear:** check that both are on the same network and that DuoLight may use the local network (*Settings, Apps, DuoLight, Local Network*). **Add a PC** takes an address.
- **The PC shows up twice** after changing between Sunshine and DuoShine: each has an identity of its own. Pair the new one and remove the old one from the menu at the top left.
- **Stutter:** lower the bitrate. Connect the PC to the router by cable, and if you can, the device too.
- **Speed of this device:** **ⓘ, Check decoding speed** measures how fast it decodes each codec, and chooses the faster of two ways for PyroWave.
- **Fine lines are wavy on a connected display:** **ⓘ, Test display modes** shows lines of one pixel in each of the display's modes, and says in which iPadOS draws with the display's own pixels. It takes about two minutes. **Compare fine lines** shows numbered squares, each drawn to make up for one way in which iPadOS may shrink the picture: choose the most even one. **Play fine lines as a film** shows whether films are shrunk too. All three are in the report.
- **Reporting a problem:** **ⓘ, Read the report** collects what happened since the app was opened. It contains no names, addresses or keys, and stays on the device until you share it.

## Current limits

- There are no on-screen game buttons, no microphone and no streaming over the internet.
- If a Duo is opened flat from the half-folded, laptop-like position, the picture stays upright until the device is turned.
- See also the [project status](../README.md#project-status).
