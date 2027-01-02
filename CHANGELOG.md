# Changelog

## 1.3.0-beta.29 (2 January 2027)

DuoLight is simpler again. Fewer settings, and one test in place of many.

- ***Way to the display* and *Correction strength* are gone.** A game goes to a display in the plain way, which was *Standard*. iPadOS may shrink what it draws for a display, and an app can't turn that off. Of the other ways only *Corrected* looked better, and with it an iPad lost frames.
- **The tests for displays are gone** from **ⓘ**: *Test display modes*, *Compare fine lines* and *Play fine lines as a film*. DuoLight no longer names a camera, which it only did for *Take over*.
- ***Test your setup* is now *Find the best settings*,** at the top of *Settings*. One button tests the network and this device, and suggests a codec and a bitrate. The separate tests of the network and the decoder, *Check decoding speed* and the action for Shortcuts are gone.
- **Always on, without a switch:** *Smooth shades (10-bit)*, and the encryption of picture and sound.
- ***Timing* is gone.** Frames are always shown with a small, steady delay, as most had it.
- Every other setting stays as you left it.

## 1.3.0-beta.28 (1 January 2027)

- ***Way to the display* has *Corrected*.** iPadOS draws some displays larger than they are and then shrinks the picture, which makes fine lines wavy. *Corrected* draws the game so that it comes out right after that. It works with every codec, in full colour, and changes at once. Fine detail comes much closer to the display's own pixels. Single bright pixels, such as white lines of one pixel, can't come out exact.
- ***Correction strength***, below it, has five steps from softer to sharper, as it isn't known exactly how iPadOS shrinks. It changes at once too.
- **Reports** say how long the graphics chip takes for a corrected picture, and how many were done too late.

## 1.3.0-beta.27 (1 January 2027)

- ***Compare fine lines***, under **ⓘ** while a display is connected. iPadOS draws some displays larger than they are and then shrinks the picture, and an app can't turn that off. But it can draw so that the right picture comes out, if it is known how iPadOS shrinks. The test shows numbered squares of fine lines, each drawn for one way. The one that looks even tells which it is.
- ***Play fine lines as a film***, in the same place, shows whether iPadOS gives a film the display's own pixels, and whether the display has it to itself.
- Fixed: *Test display modes* now says clearly when a mode was refused, and a report made after it names this device's screen again instead of the display's.

## 1.3.0-beta.26 (1 January 2027)

- ***Test display modes***, under **ⓘ** while a display is connected. iPadOS can draw for a display at another size than the display has and then shrink it, which makes fine lines wavy however the picture gets there. The test goes through the display's modes, shows lines of one pixel in each, and writes down how large iPadOS draws. It changes nothing for games.

## 1.3.0-beta.25 (1 January 2027)

- ***Way to the display* has *Straight through*.** What the PC sends goes into the system's video layer still packed, in a window with nothing else in it, and nothing passes through Metal. It is there to find out whether a display then gets the picture with its own pixels. It changes at once. *HDR brightness*, the other looks and the figures don't count with it, and it needs HEVC, AV1 or H.264.

## 1.3.0-beta.24 (1 January 2027)

- Fixed: **with *Way to the display* on *Video*, a game was darker than with *Standard*.** A display shows a video as bright as it says it is, where DuoLight wrote ordinary white as 100 nits instead of 203.
- ***Way to the display* has *Take over*, the new standard.** An iPad puts the picture for a display together larger than the display and then shrinks it, which makes fine lines wavy. *Video* didn't change that. *Take over* asks the system to set the display up for the game alone, much as it does for a film. The display may turn black for a moment. iPadOS offers this only to apps that name a camera. DuoLight never opens it.
- DuoLight chooses the display's mode itself before a game begins, also if it is the one that is there already.
- **Reports** say whether the display was taken over, and whether it then gets a picture with its own pixels.

## 1.3.0-beta.23 (1 January 2027)

- **Way to the display,** under *Resolution* while a display has the game. iPadOS can enlarge what an app draws for a display and then shrink it again, which makes fine lines wavy although the size is right. *Video*, the new standard, hands the game over as a film's pictures instead. *Video, 4:2:0* does the same with less colour, and *Standard* is the way it was. It changes at once.
- **Reports** say which way the picture takes to a display, and how many pictures the system showed without putting them together with anything else.
- Fixed: **on a big display with *Force HDR*, everything was twice as bright as it was made.** That came with beta 22, whose reason for it was wrong: iPadOS gives such a display ordinary white as it does any other. A test picture that seemed to end at more than 4,000 nits on a TV that reaches 2,200 did so because of the TV's picture mode for the iPad's input. See *Force HDR* in the guide.

## 1.3.0-beta.22 (1 January 2027)

- Fixed: **HDR was only half as bright on a big display with *Force HDR*.** iPadOS sends ordinary white to such a display at 100 nits, and HDR pictures count on 203. So a TV that reaches 2,200 nits seemed to end at more than 4,000. DuoLight now makes up for it, and everything has the brightness it was made with, the figures over the game too. The device's own screen stays as it was.
- Fixed: **HDR brightness** didn't hold the picture to the chosen figure on a big display, if the game went beyond it.
- **HDR brightness** also has 1,800, 2,200, 2,500 and 4,000 nits.
- **Reports** say how ordinary white is given to the screen.

## 1.3.0-beta.21 (31 December 2026)

- **HDR brightness** works at once again. Since beta 19 it only told the PC, and a game doesn't listen before it starts again. Now DuoLight also keeps the picture below that figure itself. It works with *Force HDR* and with PCs that don't follow the setting, too. *Automatic* leaves the picture as it was made.
- **Reports** say how much of an HDR picture is how dark, as it came from the PC, every 20 seconds. That shows whether details in dark places are missing in what was sent.

## 1.3.0-beta.20 (31 December 2026)

- **Timing: Quick, on trial,** under *Motion*. The system has a place for each picture two refreshes ahead, even if it is drawn much sooner. *Quick* asks for no place, so a picture can be shown as soon as the screen takes it, up to a refresh earlier: 8 ms at 120 Hz. Whether it does depends on the device. If the game gets less smooth, go back to *Even*.
- **Reports** say how long after the system's call each picture was on the screen.

## 1.3.0-beta.19 (31 December 2026)

- **Less delay with HDR.** iOS took an extra step for every HDR picture, to fit its highlights to the screen, and that kept the game from going straight to it. DuoLight now fits them itself while it draws. Highlights may look slightly different from before.
- **Choosing the picture late** now works more often. It waited less whenever a picture was shown late, also when that was the system's doing.
- **Reports** say how long drawing takes, and how much of that is waiting for the graphics chip.

## 1.3.0-beta.18 (31 December 2026)

- **Less delay before the screen.** DuoLight chose the picture for each refresh as soon as the system asked for one. Now it waits until there is just enough time left to draw, so a newer picture can still make it. It measures how long drawing takes, and waits less when a picture comes too late.
- **Reports** say how far ahead the system asks for its pictures, how much later DuoLight chose them, how many the system dropped, and when the menu was open.

## 1.3.0-beta.17 (31 December 2026)

- Fixed: **with HEVC, the screen could turn brighter or darker when the bitrate changed,** and after a frame was lost on the way. *Accurate brightness* took the picture for SDR then, and went back to your own brightness until the next change. For the same reason, *Settings* could say that the game isn't in HDR.
- **Reports** say when your own brightness comes back.

## 1.3.0-beta.16 (30 December 2026)

- **Changing the codec recovers sooner.** If the new codec doesn't show, DuoLight asks for a fresh picture after a second and sends your choice again half a second later, instead of after four. If you turn back or choose another codec meanwhile, that one is sent. A late picture of the old codec no longer passes for the new one.
- **Coming back to a game with an external display:** DuoLight also waits when the display was unplugged while you were away, and a screen that is just going away no longer decides which size the PC gets.
- *Settings* says that games have the big display while it's connected.
- **Reports** say which encoder and which screen the PC uses, and how long a new codec took to show.
- Best with DuoShine 1.4.0-beta.14.

## 1.3.0-beta.15 (30 December 2026)

- **Back to the streaming of 1.3.0-beta.9.** *Dynamic Bitrate*, the newer PyroWave decoder and the handling of changes from 1.3.0-beta.10 to beta.13 are taken out. Your settings stay. What follows is new since beta.9.
- **Changing the codec or the bitrate during a game:** when the PC doesn't answer, the game goes on, and DuoLight asks what arrived. Before, one missing answer started the stream anew. When you turn quickly through several choices, only the last one is sent.
- **The codec you choose is kept,** also when the stream has to start again. DuoLight tries it twice more before it leaves anything out, and no longer moves the game to the TV because of it.
- **The TV stays dark while DuoLight only starts over.** Needs DuoShine 1.4.0-beta.13.
- **External displays:** coming back to a game waits for the display, so that the PC gets the display's size at once, not the iPad's. *Settings* opens on *Big display* while one is connected.
- **Force HDR,** under *HDR*: for a display that shows HDR although iPadOS says it can't.
- On the folded iPhone Duo, the figures stay clear of the controller's row.

## 1.3.0-beta.13 (29 December 2026)

- **Dynamic Bitrate** checks for spare Wi-Fi capacity using the video you are already receiving. With DuoShine 1.4.0-beta.11, DuoLight can compare frames sent with different packet spacing before trying a higher bitrate. A few late frames carry less weight than actual frame loss.
- **Original PyroWave decoder** is available under **ⓘ → Compatibility**. Turn it on to use the earlier decoder for the next stream or decoder test on this device. The newer decoder stays on by default.

## 1.3.0-beta.12 (29 December 2026)

- **Dynamic Bitrate** leaves more room on Wi-Fi when a few frames keep going missing every few seconds. An occasional uneven arrival no longer erases all the signs that Wi-Fi has improved. The report explains what held the bitrate down.
- **Changing codecs** now waits for a picture decoded with your choice. If it takes too long, DuoLight asks for a fresh frame, tries the switch again, then reconnects with your latest choice if needed. A refusal from the PC leaves your saved choice intact.
- **Decoder test** results now show the median time, the 99th percentile, the threshold for a late frame and the estimated decoding capacity.

## 1.3.0-beta.11 (29 December 2026)

- **Dynamic Bitrate** can now lower the target as Wi-Fi slows, even before the first skipped frame. It looks for signs the connection has improved before raising the target, and waits longer after an increase that didn't work. It uses the frame rate of the current stream. DuoShine 1.4.0-beta.9 reports how it spaces packets to help with this.
- **After a Wi-Fi interruption**, DuoLight checks the target with the PC. If replies go missing, it keeps trying the latest bitrate while the game plays.
- **PyroWave** copies less data while preparing each frame for the graphics chip. *Check decoding speed* also measures the two stages of decoding on devices that support it.

## 1.3.0-beta.10 (29 December 2026)

- **Dynamic Bitrate (alpha).** Turn it on under *Connection* for Wi-Fi. The bitrate you set becomes the maximum. DuoLight lowers the target when frames keep arriving late or getting lost, then raises it gradually when Wi-Fi recovers. The codec, frame rate and cable settings stay as you chose them. With DuoShine 1.4.0-beta.8, PyroWave can take the new bitrate between frames.
- **Changing settings during a game.** Quick turns of the controller are grouped together. DuoLight waits for one change to finish before sending the latest choice. If a reply goes missing, the stream can keep playing while DuoLight checks with the PC.

## 1.3.0-beta.9 (29 December 2026)

- **Folding and unfolding an iPhone Duo changes nothing that the PC sends.** The picture is the inner screen's, and folded or half folded it is fitted into the screen in use. Before, the PC set up anew each time, with green or black for seconds. The outer screen and half folded now take the inner screen's settings, unless something is set for them, and the outer screen no longer starts with a lower bitrate of its own.
- Fixed: on an iPhone Duo's inner screen, the game was drawn and asked for with too few pixels, so it was blurred, and the figures ran out at the right, too large.
- **The figures come in three sizes,** *Small*, *Medium* and *Large*: beside their style in the menu, in the controller's row and in *Settings*. They are a little smaller on the outer screen, and never run out of the screen. The notes over the game fit the outer screen too.
- The note about a slow Wi-Fi waits ten seconds after a start and after a change of the picture.
- **PyroWave:** each frame is now decoded on its own, so nothing is left over from the one before. PyroWave's broken picture at a start is mended by DuoShine 1.4.0-beta.7.

## 1.3.0-beta.8 (29 December 2026)

- **Test your setup,** at the top of *Settings* and of ⓘ. *Find the best settings* tests the network and then what this device decodes, says which codec and bitrate to use on this connection and what set the limit, and changes nothing until you say so. Needs DuoShine 1.4.0-beta.6 or newer.
- **Network test:** the PC sends more and more, and each step shows what was lost, the delay, the jitter and the longest pause. Both link speeds are shown where they are known.
- **Decoder test** with any codec, resolution, frame rate, bitrate, 4:4:4 and HDR, for 5 seconds or for a minute. It can look for the largest bitrate of PyroWave.
- **A slow Wi-Fi is noticed during a game.** A short note offers a lower bitrate, and the menu has the way back. No setting is changed. *When Wi-Fi is slow* says which bitrate is offered.
- **Wi-Fi's link speed,** told by a shortcut through the new action *Tell DuoLight the Wi-Fi speed*. When a game starts on what seems to be an 80 MHz channel, DuoLight says so.
- **Bitrate goes up to 2,400 Mbps** with DuoShine, for a wired network of 2.5 Gbps. Above 1,200 Mbps takes DuoShine 1.4.0-beta.6 or newer. At the very highest bitrates a frame has little or no room for loss protection, which only a good cable gets along with.

## 1.3.0-beta.7 (28 December 2026)

- **Resolution** takes the place of *Sharpness*: *Automatic*, 4K, 1440p, 1080p or a height of your own. The menu shows the size that it comes to. *Automatic* gives every pixel of the screen its own, as before. A value set for *Sharpness* is dropped.
- **External displays get true 4K.** Some offer a drawn-larger picture such as 6016 x 3384, and DuoLight took it. It now takes 3840 x 2160 where the display has it, and draws in the mode's own pixels.
- **With an external display, the game and everything that belongs to it are on the display:** the figures, the notes and the controller's row of settings, made larger. The device shows no second picture. It is a nearly dark touchpad for the PC's pointer, with buttons for the menu, the keyboard, Steam's menus and leaving.
- **Type on the PC.** *Keyboard*, in the menu for fingers and beside an external display, brings the system's keyboard, with Esc, Tab, Ctrl, Alt, Shift, the arrows and Del above it.
- **Going over between Wi-Fi and cable is quicker and holds up better.** A new way is tried every second at first. While the old way is gone, the stream waits for the new one, and a picture that doesn't arrive starts it anew after three seconds.
- **Without any network, DuoLight says so** and waits, without giving up, and goes on the moment there is one.
- With DuoShine 1.4.0-beta.5 or newer, the PC is told whether the device is on Wi-Fi.
- **Reports keep what matters:** the engine's repeated lines are counted instead of pushing out the rest, every line has the time, and the display's modes and how long each step of a start or a move took are in it.

## 1.3.0-beta.6 (28 December 2026)

- **Wi-Fi and cable have settings of their own:** bitrate, codec, 4:4:4 and loss protection. For example, HEVC with 200 Mbps on Wi-Fi and PyroWave with 800 Mbps by cable. DuoLight sees by itself which way leads to the PC.
- **Plug in a cable in the middle of a game, and the game goes on over it,** with the settings for the cable. Pull it, and the game goes on over Wi-Fi. The picture doesn't stop, and nothing connects anew. This needs DuoShine 1.4.0-beta.4. With an older one, and with Sunshine, DuoLight connects anew by itself, which takes a few seconds.
- **Every setting has one place.** What goes by the connection is set for Wi-Fi and for the cable. Picture and sound are set for each screen. The controller and encryption are the same everywhere, so nothing changes under your thumbs when a display is plugged in.
- **Everything can be taken back:** a changed setting says what it goes back to. *Settings* lists the games that have settings of their own, and resets one of them, or what counts for every game.
- Settings made before move to their new place by themselves. By cable, everything stays as it was. Wi-Fi gets the same, except for PyroWave and for more than 300 Mbps, which few networks carry: there it begins with HEVC and DuoLight's own bitrate.
- **External displays:** since iOS and iPadOS 27, an app has to ask for a connected display. DuoLight now does, for as long as a game runs, so the game fills the display and the device has the controls. An iPad may keep its own desktop there. Then move DuoLight's window to the display: the game takes the display's size, speed and HDR, and its settings.


## 1.3.0-beta.5 (28 December 2026)

- **5.1 and 7.1 in headphones with Spatial Audio** go to iOS as separate channels. iOS then places them around you and can follow your head. Before, DuoLight placed them itself and handed on two channels, which iOS took for ordinary stereo and placed once more, so surround sounded worse than stereo. With Spatial Audio off in iOS's sound controls, DuoLight still does it alone.
- DuoLight's own surround in headphones is no longer thin beside stereo. What is in front now stays as the game made it, and only the sides and the back are placed around you.
- 7.1 on a display or receiver with 5.1 plays on its six speakers, where it used to become stereo. *Volume* works with separate speakers too.
- iOS can take a display or receiver for stereo at first. DuoLight now asks it for more channels whatever it says, and starts the sound anew if that is needed. If iOS still says stereo, **Force surround**, under *Sound*, sends every channel anyway.

## 1.3.0-beta.4 (28 December 2026)

- Fixed: the figures could slow down what they measure. On an iPhone, *Card* and *Path* halved the frames shown, from 120 fps to 60. Anything above the game gives iOS more work for every frame, so the figures are now part of the game's picture. They look as before.
- Fixed: a damaged PyroWave frame could stop the picture for good, with 0 fps from the PC. After that, every game stayed at *Starting* until DuoLight was closed completely. Such a frame is now left out, and the next one shows as usual.
- If data arrives for 8 seconds without one whole frame, DuoLight connects again by itself.
- If the last game still holds up the next one after 15 seconds, DuoLight says so and what helps, where it used to wait without end.

## 1.3.0-beta.2 (27 December 2026)

- **Accurate brightness**, under *Colour*. HDR is made for a screen on which ordinary white has about 203 nits, and until now you had to guess where that is on the slider. While a game shows HDR, DuoLight finds the place and sets the screen to it, says so the first few times, and puts your own brightness back when you leave. If you move the slider yourself, that counts for the rest of the game. The setting says whether it is right at the moment. It is on by default and can be turned off in both menus and in *Settings*.
- Fixed: ordinary white in HDR was brighter than it was made. iOS counts it as 100 nits in the format that DuoLight used, and HDR pictures count on 203. If a game's own HDR settings were chosen by eye, set them once more.
- Fixed: at 120 fps, the picture could hitch for seconds at a time while the PC's clock and the screen's drifted past each other. DuoLight now keeps a little more in reserve where that happens, 2 milliseconds at most.
- *Too slow for this* no longer blames the device when Wi-Fi holds frames up. If iOS slows the device down because of heat, the figures say that it's too hot.
- PyroWave's decoder can do with less memory traffic, which is what holds it up on Apple's chips. *Check decoding speed* compares both ways, in time and in every pixel, and the device uses the faster one from then on.
- The report says why frames were skipped, how warm the device is, and whether Low Power Mode is on.
- **The whole number of a beta** is in *About this device* and in the report, such as 1.3.0-beta.2 (21). Before, every beta of 1.3.0 called itself 1.3.0.
- *Line* fits beside the panel for fingers on a narrow screen, such as the outer one of a folded iPhone Duo, when it says what is wrong.
- True Tone changes the colours less while DuoLight is open, as iOS offers it for games.

## 1.3.0-beta.1 (27 December 2026)

- **New figures** over the game, in three styles that belong to the rest of the app. *Line* is one row. *Card* adds the last half minute as a graph and shows where the delay comes from. *Path* follows the picture from the PC through the network to your screen. A tap on the figures goes to the next style, and the menu has them all, with *Off*. Figures that were on before are now *Line*.
- **The figures say what is wrong**, in words and in gold: whether the PC is too busy, the Wi-Fi drops frames or holds them up, or the device is too slow. If a game only draws fewer frames by itself, nothing is blamed.
- **A screen made for your device,** while you play. *The PC's screen*, under *Sharpness*, gives the game a screen with exactly this device's size, speed and HDR. The TV goes dark and comes back when you leave, and the game keeps running all the while. *Same as the TV* leaves the PC's screen alone. This needs DuoShine 1.4.0 on SteamOS, where it is allowed once in DuoShine's panel.
- **HDR brightness,** under *Colour*. DuoLight tells the PC and the game how bright this screen can get, where a fixed figure was used before, up to 4,000 nits. A game's own calibration then matches what you see. *Automatic* works it out from the screen, and you can choose a figure yourself. This needs DuoShine 1.4.0 on SteamOS.
- **Leaving with the controller is quicker:** press both small middle buttons and keep them down for a second. A ring shows how long. Let go earlier and the menu stays open. In the menu's row, *Leave* is one step to the left of the first setting.
- If no picture arrives at the start, DuoLight tries the TV's screen before it leaves out anything else.
- On a narrow screen, such as the outer one of a folded iPhone Duo, the panel for fingers is no longer pushed past the edge by the line with the picture's details.

## 1.2.2 (27 December 2026)

- **Wake it** can reach a sleeping PC. iOS holds back the usual wake signal of an app like this one without saying so, so DuoLight now sends it through Bonjour too, the way devices announce themselves on a network. While it waits, the home screen says so. If the PC stays asleep, it says what waking needs. A PC with SteamOS also needs DuoShine 1.3.1.

## 1.2.1 (27 December 2026)

- The chosen game's wide picture fills the page behind the row of covers and changes as you go along it, as in Gaming Mode. The large copy of the cover above the row is gone. A game without a wide picture gives the page the colours of its cover.

## 1.2.0 (27 December 2026)

- **A new menu over the game**, in two shapes. A tap brings a panel at the side, with sliders and buttons for every setting. Both small middle buttons of the controller bring a row at the bottom: left and right choose, up and down change. Whichever was used last decides, also while the menu is open.
- **Steam menu** and **Quick Access** are in the panel. With a controller, hold the left of the two small middle buttons for one and the right one for the other. *Hold for Steam* turns this off for a game with long presses of its own.
- With DuoShine 1.2.2, the codec, HDR, 10-bit and 4:4:4 change while the game goes on, in a fraction of a second. If the PC can't do it, the setting goes back and says why.
- **The controller works everywhere:** on the home screen, up leads to the buttons at the top and the right middle button opens the settings, which can be changed with the controller too. B stops a game that is still starting. Adding a PC by its address still needs the keyboard.
- **Steam's wide pictures** are behind the games on the home screen, as in Gaming Mode. This needs DuoShine 1.3.0 on SteamOS.
- **Settings**, on the home screen, holds everything that the menu does, for every game or for one, without starting it.
- **Figures**, in the menu, stay on the screen while playing: size, codec, HDR, colour, bitrate, frames shown, arrived and lost, pauses in the network, and where the delay comes from.
- The bitrate shown includes the loss protection, so it can be compared with the one that was set.
- Going through the codecs with a controller no longer asks the PC for each one on the way. DuoLight waits until you stop, and for one codec to be on the screen before it asks for the next.
- DuoLight stops looking for PCs while a game is played, and asks for the system's Game Mode.
- Fixed: with *Timing, Even*, some frames that had arrived were never shown. At 120 fps, 110 could reach the screen in a moving picture.
- Fixed: after a change that needed a new connection, DuoLight could give up at the first silence. It now looks for the PC for up to 75 seconds, long enough for Gaming Mode to start again, and leaves out no codec or colour that has just been working. *Leave* is there meanwhile.
- Fixed: after leaving a game through the menu, the home screen didn't react to the controller.
- Fixed: a game without a cover showed Sunshine's empty grey box. It now has a cover with its name. A cover that didn't arrive is asked for again.
- Fixed: the home screen called a PC quiet, and offered to wake it, when it had only missed one question.

## 1.1.0 (26 December 2026)

- Six colours to choose from: Sunset, Blue, Violet, Mint, Graphite and Dusk. The colour applies to the app and to its icon on the Home Screen.
- The home screen, pairing and all sheets follow the device's light or dark appearance. Over a game, everything stays dark, so that it can be read on any picture.
- A new icon, made of Liquid Glass, with a dark and a tinted version.
- Fixed: a game's picture could be larger than its place and push other parts of the home screen aside.

## 1.0.2 (26 December 2026)

- Added the licences of all included software to the app, under *About this device, Licences*, with the version and a link to the source code.
- Fixed: a PC that didn't answer at once when it was found stayed missing until the app was opened again.
- Reworked the documentation.

## 1.0.1 (25 December 2026)

- DuoLight asks before it closes another game on the PC, also when it reconnects by itself.
- The question says what closing will do. DuoShine on SteamOS leaves Steam games open, and DuoLight now says so.
- A PC is identified by its key alone. Its name and address are accepted only from a PC that has proven its key.
- Pairing stops if no PIN can be generated.

PCs saved by 1.0.0 have to be paired again.

## 1.0.0 (25 December 2026)

First release.
