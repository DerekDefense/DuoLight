# User guide

Installation and the first steps are in the [README](../README.md#getting-started).

## Controls

Everything works with a controller alone, and by touch. Hints on the screen show the buttons of the controller in use.

| | Controller | Touch |
| --- | --- | --- |
| Open the dials (Tune) | both middle buttons together | tap the game, then **Tune** |
| Choose and turn a dial | left stick or D-pad | slide on a dial |
| Finer settings of a dial | A | tap the dial |
| See the difference | X | the button of that name |
| Move the dividing line, zoom | right stick or D-pad, triggers | drag, two fingers |
| Back to the game | both middle buttons, or B | **Done** |
| Choose a colour | up on the home screen, then left and right | the palette at the top |
| Leave the game running on the PC | **Leave** in Tune | tap the game, then **Leave** |
| Close a game on the PC | Y on the home screen | **Close it** |

DuoShine on SteamOS hands games to Steam and can't close them. **Stop it here** appears there instead, and the game stays open in Steam.

If another game is still running on the PC, DuoLight names it and asks before closing it.

<img src="images/duo-home-light.jpg" width="380" alt="The home screen in light mode"> <img src="images/duo-home-dark.jpg" width="380" alt="The home screen in dark mode">

## Tuning

Six dials cover the settings: **Detail, Sharpness, Motion, Colour, Sound** and **Controller**. Turning a dial moves its main setting. Opening it shows the finer ones, such as the codec under *Detail* or 4:4:4 under *Colour*. The game keeps running behind them.

Changes belong to the current game and screen, and return the next time. **Use for every game** makes them the default for that screen.

- **Detail (bitrate)** starts at 100 Mbps on the outer screen, 150 Mbps on the inner screen, and 200 Mbps on iPad and external displays. It goes up to 1,200 Mbps with DuoShine and 780 Mbps with Sunshine. PyroWave needs more than the other codecs, so it has a value of its own, 500 Mbps at first.
- **Motion** shows frames with a small, steady delay for even movement. *Timing: Soonest* shows them as early as possible instead.
- **HDR, codec, 4:4:4 and the speaker layout** need a new connection, which takes about a second. With DuoShine, size, frame rate, bitrate and error correction change without one.
- **Video encryption** is on by default and can be turned off. Controller input is always encrypted.

### See the difference

![4:2:0 beside 4:4:4](images/duo-compare.jpg)

A dividing line shows the picture before a change on one side and after it on the other. For 4:4:4 and HDR, the lesser version of the same frame is simulated, so both sides show the same moment. The line moves to the place where the difference is greatest.

### The status strip

The strip at the top shows what is received and displayed. Orange marks a value that differs from the one requested, and the setting explains why.

## Colour and icon

The palette at the top of the home screen offers six colours. The page changes at once, and the icon on the Home Screen changes when you are done.

<img src="images/duo-colours-light.jpg" width="380" alt="Choosing one of the six colours, in light mode"> <img src="images/duo-colours-dark.jpg" width="380" alt="The same in dark mode">

Each colour has a light and a dark side, and follows the device's appearance. A game with a picture of its own colours the page instead. Over a running game, everything stays dark glass.

If DuoLoader gave DuoLight another icon, that one stays.

## iPhone Duo

<img src="images/duo-table.jpg" width="400" alt="Half folded: the game above, the dials below"> <img src="images/duo-lens.jpg" width="400" alt="Half folded: the game above, a magnified map below">

A game continues when the device is folded or unfolded, and each screen has its own setup. With DuoShine, the game is also redrawn at the size of the new screen.

Half folded, the game is on the upper half. The lower half holds the dials, a touchpad for the PC's pointer, or the **lens**, which magnifies a part of the game, such as the map. The lens remembers its place in each game.

## iPad and external displays

<img src="images/ipad-tune.jpg" width="400" alt="The dials on the iPad"> <img src="images/ipad-display.jpg" width="400" alt="The iPad as control panel for an external display">

Connect a display by USB-C and the game moves to it, at the display's size, frame rate and HDR. The iPad shows the dials, the lens and a chart of the delay in each step.

## Troubleshooting

- **The PC doesn't appear:** check that both are on the same network and that DuoLight may use the local network (*Settings, Apps, DuoLight, Local Network*). **Add a PC** takes an address.
- **The PC shows up twice** after changing between Sunshine and DuoShine: each has an identity of its own. Pair the new one and remove the old one from the menu at the top left.
- **Stutter:** lower *Detail*. Connect the PC to the router by cable.
- **Speed of this device:** **ⓘ, Check decoding speed** measures how fast it decodes each codec.
- **Reporting a problem:** **ⓘ, Read the report** collects what happened since the app was opened. It contains no names, addresses or keys, and stays on the device until you share it.

## Current limits

- There are no on-screen game buttons, no microphone and no streaming over the internet.
- If a Duo is opened flat from the half-folded, laptop-like position, the picture stays upright until the device is turned.
- See also the [project status](../README.md#project-status).
