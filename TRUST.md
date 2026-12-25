# Can I trust it?

For the owner, before installing DuoLight on the iPhone Duo and iPad and DuoShine on the PC. Written on 25 December 2026 by the agent that checked them.

**In short:** I found nothing that speaks against installing DuoLight, and DuoShine 1.0.0 on SteamOS. In the recordings both talked only to each other and to your own network. DuoLight's complete recording is from a simulated iPad Pro; on the iPhone Duo there is only a part of one. Leave the Windows installer alone: nobody has checked it. And no check can promise that there is no mistake left.

## What they are made from

| | Made from | How that was checked |
| --- | --- | --- |
| **DuoLight** | Moonlight's streaming engine, the libraries of Moonlight's own iOS app, PyroWave, and about 5,000 lines written for it | Every borrowed file was compared with its maker's. The libraries and PyroWave are the same to the last bit. In the engine, 5 files have 36 lines of our own, all marked |
| **DuoShine** | Sunshine of May 2026 with its whole history, Sunshine's six security fixes of September 2026, PyroWave, Valve's Gamescope with one change, and Ubuntu's current libraries | Each security fix was compared with Sunshine's, and Sunshine's own tests for them pass |

Few have read the lines written for the two. That is the weakest point in this table. They are all in the open, and another person or another program can read them. An independent review of DuoLight did, after 1.0.0, and found the last two faults in the next list.

## What was checked, and what was found

**Whom they talk to.** Every packet a whole computer sent and received was recorded while they were used. [The tables are here](docs/traffic.md).

- **DuoLight** on a simulated iPad Pro talked only to the PC it played from, and asked only the local network where that PC is.
- **On the simulated iPhone Duo** the recording broke off when the test PC hung, and some packets were missed. What it has, from pairing to the first dial, shows the same. Folding during a game was not recorded. GitHub had no Mac free to try again.
- **DuoShine** talked only to the device it played on, and told the local network that a gaming PC is here. In five idle minutes it sent nothing. The one time it goes further is when you type `duoshine update`: it asks GitHub for the newest version.

**What was wrong, and is mended**

| Found | Mended in |
| --- | --- |
| DuoShine lacked six security fixes that Sunshine published in September 2026 | 1.0.0 |
| While looking for a PC, DuoLight made the system ask your network's name server about the word "local". Harmless, but more than it promises | DuoLight, now |
| Two parts of DuoShine used the sound connection at the same time, which now and then ended or froze it at the end of a game. Sunshine has the same fault | 1.0.0 |
| `duoshine extras hdr` gave the program the right to do nearly anything on the PC | it is gone; `duoshine screen on` gives HDR without it |
| Every change to the source at once became what you would have installed | only numbered versions are offered, you are asked first, and the installer accepts only the exact file that was released |
| DuoLight closed another game that had started on the PC meanwhile, without asking, when it connected again by itself. What that game hadn't saved was lost | the source, but not DuoLight 1.0.0 |
| DuoLight believed whoever answered on the network about a PC's name and address. It sent nothing private there, but a paired PC could seem to be off | the source, but not DuoLight 1.0.0 |

**What was tried and worked:** pairing, playing, folding, mouse and controller on pretend PCs with a real Gamescope; Sunshine's own tests, 357 passed and 7 that need hardware or Windows were left out; and installing, updating and uninstalling the published 1.0.0 with the README's own words.

**What is known and not mended:** DuoShine 1.0.0 crashes on a PC without PipeWire. SteamOS always has it.

## What can't be known

- **Whether the lines written for it have a mistake in them.** Looking for mistakes finds some. It never shows that there are none.
- **How they behave on your own devices.** All of this ran on simulators and pretend PCs. A simulator runs the same app code, but Apple's system underneath differs. SteamOS itself, a real graphics card, a real iPhone Duo and a real iPad have not been tried.
- **What happens if someone gets into your GitHub account.** They could publish a DuoShine of their own, with a valid signature, and `duoshine update` would offer it to you. Nothing here protects against that except the account itself: see the next part.
- **What GitHub, Apple, Valve, Ubuntu and the makers of the borrowed parts do.** They are trusted, as they are by everyone who uses them.
- **The Windows installer has not been checked.** It builds. It has never been run, and no one has recorded whom it talks to. Leave it alone until someone has.

## What you can switch on

None of this was changed for you. On github.com, signed in:

1. **Two-factor sign-in,** the most important one. Your picture at the top right, *Settings, Password and authentication, Enable two-factor authentication*. A passkey on your iPhone is the easiest and the safest.
2. **Releases that can't be changed.** In DuoShine: *Settings, General*, down to *Releases*, tick *Enable release immutability*. After that nobody can swap a file in a release, not even with your account. It counts for releases made from then on, so 1.0.0 itself stays changeable.
3. **A guard for the source.** In DuoShine: *Settings, Rules, Rulesets, New ruleset, New branch ruleset*. Name it, set *Enforcement status* to *Active*, under *Target branches* add *Include default branch*, and tick *Restrict deletions* and *Block force pushes*. Then nobody can rewrite what was there. The same in DuoLight.

   If you also tick *Require a pull request before merging*, the release can no longer move `main` by itself. It will tell you what to merge.

## How to repeat the checks

| To check | Do this |
| --- | --- |
| Whom DuoLight talks to | On GitHub, in DuoLight: *Actions, Traffic, Run workflow*, and choose a device. It takes about 40 minutes once GitHub has a Mac free, and is given up if none is free within 15 minutes. Open the run and read the table |
| Whom DuoShine talks to, whether it plays, and Sunshine's tests | In DuoShine: *Actions, SteamOS, Run workflow* |
| That a DuoShine file is what GitHub built from the source | On any computer with [GitHub's `gh`](https://cli.github.com), beside the file: `gh attestation verify duoshine-steamos.tar.gz --repo DerekDefense/DuoShine` |
| The same for DuoLight's IPA | `gh attestation verify DuoLight.ipa --repo DerekDefense/DuoLight` |
| That the borrowed parts of DuoLight are the makers' own | On a Mac, in DuoLight's folder: `tools/compare_parts.sh` |
| That installing, updating and uninstalling work as the README says, and the signatures are right | In DuoShine: *Actions, Published, Run workflow* |
| Whether Sunshine has published a newer security fix | It is looked up every day, and you get a mail from GitHub if DuoShine lacks one |

On your own iPhone you can watch DuoLight yourself: *Settings, Privacy & Security, App Privacy Report*, turn it on, and look under *App Network Activity* after a few days of playing. No address on the internet should be listed for DuoLight.

## How to remove everything

- **DuoLight:** hold its icon, *Remove App, Delete App*. Its settings and pairings go with it. Its key stays in the device's Keychain, as Apple does with every app, and is useless without the app. To make the PC forget the device as well, run `duoshine web`, open the address it shows, and remove the device under *Troubleshooting, Unpair Devices*.
- **DuoShine on SteamOS:** in Desktop Mode, in Konsole: `duoshine uninstall`. If you used `duoshine extras dualsense`, it tells you the one command that removes that file. The Decky panel is removed in Decky's own list.
- **DuoShine on Windows:** *Settings, Apps, Installed apps, Sunshine, Uninstall*. It goes by Sunshine's name there.
