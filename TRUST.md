# Can I trust it?

For the owner, before installing DuoLight on the iPhone Duo and iPad and DuoShine on the PC. Written on 25 December 2026 by the agent that checked them.

**In short:** this page isn't finished. The recordings of whom the apps talk to are still being made, so please don't decide by it yet.

## What they are made from

| | Made from | How that was checked |
| --- | --- | --- |
| **DuoLight** | Moonlight's streaming engine, the libraries of Moonlight's own iOS app, PyroWave, and about 5,000 lines written for it | Every borrowed file was compared with its maker's. The libraries and PyroWave are the same to the last bit. In the engine, 5 files have 36 lines of our own, all marked |
| **DuoShine** | Sunshine of May 2026 with its whole history, Sunshine's six security fixes of September 2026, PyroWave, Valve's Gamescope with one change, and Ubuntu's current libraries | Each security fix was compared with Sunshine's, and Sunshine's own tests for them pass |

As far as I know, no person has read the lines written for the two, only Claude. That is the weakest point in this table. They are all in the open, and another person or another program can read them.

## What was checked, and what was found

*Still being written: the recordings and what they show.*

## What can't be known

- **Whether the lines written for it have a mistake in them.** Looking for mistakes finds some. It never shows that there are none.
- **How it behaves on your own devices.** All of this ran on simulators and pretend PCs. A simulator uses the same app code, but Apple's system underneath differs.
- **What happens if someone gets into your GitHub account.** They could publish a DuoShine of their own, with a valid signature, and `duoshine update` would offer it to you. Nothing here protects against that except the account itself: see the next part.
- **What GitHub, Apple, Valve, Ubuntu and the makers of the borrowed parts do.** They are trusted, as they are by everyone who uses them.
- **The Windows installer has not been checked.** It builds. It has never been run, and no one has recorded whom it talks to. Leave it alone until someone has.

## What you can switch on

None of this was changed for you. On github.com, signed in:

1. **Two-factor sign-in,** the most important one. Your picture at the top right, *Settings, Password and authentication, Enable two-factor authentication*. A passkey on your iPhone is the easiest and the safest.
2. **Releases that can't be changed.** In DuoShine: *Settings, General*, down to *Releases*, tick *Enable release immutability*. After that nobody can swap a file in a release, not even with your account. It counts for releases made from then on.
3. **A guard for the source.** In DuoShine: *Settings, Rules, Rulesets, New ruleset, New branch ruleset*. Name it, set *Enforcement status* to *Active*, under *Target branches* add *Include default branch*, and tick *Restrict deletions* and *Block force pushes*. Then nobody can rewrite what was there. The same in DuoLight.

   If you also tick *Require a pull request before merging*, the release can no longer move `main` by itself. It will tell you what to merge.

## How to repeat the checks

| To check | Do this |
| --- | --- |
| Whom DuoLight talks to | On GitHub, in DuoLight: *Actions, Traffic, Run workflow*. After about half an hour, open the run and read the table |
| Whom DuoShine talks to, whether it plays, and Sunshine's tests | In DuoShine: *Actions, SteamOS, Run workflow* |
| That a DuoShine file is what GitHub built from the source | On any computer with [GitHub's `gh`](https://cli.github.com), beside the file: `gh attestation verify duoshine-steamos.tar.gz --repo DerekDefense/DuoShine` |
| That the borrowed parts of DuoLight are the makers' own | On a Mac, in DuoLight's folder: `tools/compare_parts.sh` |
| Whether Sunshine has published a newer security fix | It is looked up every day, and you get a mail from GitHub if DuoShine lacks one |

On your own iPhone you can watch DuoLight yourself: *Settings, Privacy & Security, App Privacy Report*, turn it on, and look under *App Network Activity* after a few days of playing. No address on the internet should be listed for DuoLight.

## How to remove everything

- **DuoLight:** hold its icon, *Remove App, Delete App*. Its settings and pairings go with it. Its key stays in the device's Keychain, as Apple does with every app, and is useless without the app. To make the PC forget the device as well, run `duoshine web`, open the address it shows, and remove the device under *Troubleshooting, Unpair Devices*.
- **DuoShine on SteamOS:** in Desktop Mode, in Konsole: `duoshine uninstall`. If you used `duoshine extras dualsense`, it tells you the one command that removes that file. The Decky panel is removed in Decky's own list.
- **DuoShine on Windows:** *Settings, Apps, Installed apps, Sunshine, Uninstall*. It goes by Sunshine's name there.
