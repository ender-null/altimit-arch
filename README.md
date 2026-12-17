# altimit

A custom Arch Linux live ISO for coding from a Ventoy USB stick. It runs entirely in RAM and comes as two images, one with a trimmed GNOME and one with niri (a scrolling tiling desktop), both with VS Code, Chrome, Claude, Claude Code, Node/npm/yarn/pnpm, 1Password, Riff (Spotify), Evolution, Inkscape, GIMP and adb.

Your home folder is in RAM too. `altimit` saves it to the stick as **one encrypted archive**, because the stick reads fast (140 MB/s) but writes slowly (8 MB/s), and writing many small files is slower still.

## Build (on an x86_64 machine)

```sh
sudo ./build.sh          # on Arch Linux
./build.sh --docker      # on any x86_64 Linux with Docker
./build.sh --docker niri # just one of the two images (gnome or niri)
```

The ISOs end up in `out/`. Each should be under 4 GB, so machines with enough RAM load it fully into memory at boot (`copytoram=auto`). Check the size, because above 4 GB that stops happening.

## Prepare the stick (once)

1. Install Ventoy 1.1.18 or newer on the stick (or update it), then copy `out/altimit-*.iso` to the Ventoy partition. Older versions don't reliably provide `/dev/mapper/VentoyPart`, [the device altimit mounts](https://www.ventoy.net/en/doc_linux_remount.html) to save to its own stick.
2. Boot the stick and pick an altimit ISO. Both use the same saves, so you can switch between GNOME and niri at any boot.

## Daily use

- **First boot:** you're asked to choose a passphrase. It encrypts your saves, so a lost stick doesn't expose your logins. It's also your login password at first: it unlocks the screen, which locks after 10 minutes idle and after sleep.
- **A separate login password:** run `passwd` (without `sudo`), or use Settings in the GNOME image. It changes your login and the GNOME keyring; the passphrase stays for saves only, and you still only type the passphrase at boot. The password is kept inside the encrypted save.
- **Every boot:** type the passphrase. Your home folder and Wi-Fi passwords are unpacked into RAM and you're logged in.
- **Saving** happens:
  - every 30 minutes, but only if something changed;
  - at shutdown, including the npm/yarn/pnpm caches;
  - when you click **Save to USB** (in GNOME's dock or niri's bar), or run `altimit save --all`.
- Run `altimit status` to see the saves. Three are kept in `altimit/save/` on the stick: the latest two, and the last one from an earlier day. `altimit open 2` unpacks that one into `/tmp`, to get a deleted file back.
- **Never saved:** dependencies and caches (`node_modules`, `.next`, `.expo`, `.gradle`, `.venv`...), and build output (`build`, `dist`, `out`, `target`, `Pods`...) where git ignores it. VS Code extensions aren't saved either: turn on Settings Sync and VS Code downloads them again. Source, `.env` files and git history are always saved. Run `npm install` again after a reboot; it's quick because the package cache *is* saved.
- **Containers:** Docker works, but its images, containers and volumes live in RAM and are gone after a reboot. Keep database files in a project folder instead (`-v ./data:/var/lib/...`).
- **Torrents and other big downloads:** your Downloads folder is in RAM and goes into every save. Fragments downloads to `Torrents` on the stick instead; the stick is slow to write, so pick another disk in its preferences for very big files.
- `~/Ventoy` is the stick's data partition. Put documents there to open them from any computer.
- For big builds, open the host PC's disk in Files (*Other Locations*) and work there.
- `sudo pacman -Sy <package>` works, but only until the next reboot. To keep a package, add it to `profile/packages.x86_64` (or to `variants/<name>/packages` for one image) and rebuild.
- Claude Code doesn't update itself. Rebuild the ISO to get a newer version.
- `yarn` and `pnpm` switch to the version in a project's `packageManager` field. Without one, `yarn` is Yarn Classic.
- **niri:** `Super+Shift+/` lists the shortcuts; `Super+Space` opens apps, `Super+Return` a terminal and `Super+Shift+S` saves. The bar has Wi-Fi, Bluetooth, sound and power, and your work: Claude usage, failing builds and reviews on GitHub (from `gh`), your servers and the next meeting (from Evolution's calendars). It can also show an app's revenue and active users from RevenueCat. List the servers in `~/.config/waybar/desk.json` and see `desk.py` next to it for the RevenueCat key; for Claude usage, set Claude Code's `statusLine` command to `python3 ~/.config/waybar/desk.py statusline`. Change anything in `~/.config/niri/config.kdl` and `~/.config/waybar/`.
- **Claude app:** Cowork's virtual machine is left out, because it would need several GB of RAM.
- GNOME extensions (dock, desktop icons, tray icons, memory use, Caffeine) are on by default. Turn them off or on with `gnome-extensions disable <name>` / `enable <name>`; `gnome-extensions list` shows the names.
- **SSH keys and secrets from 1Password:** in 1Password's settings, turn on *Security > Unlock using system authentication*, then *Developer > Use the SSH agent* and *Integrate with 1Password CLI*. `ssh` and `git` then use your 1Password keys, and `op run --env-file=.env -- npm start` fills in `op://` references without writing secrets to disk.
- The shell is zsh with Oh My Zsh, set up in `~/.zshrc`. Put your own plugins and themes in `~/.config/oh-my-zsh`.
- Android: use `adb` and `scrcpy` with a real phone, Expo Go, or `eas build` (cloud builds).

## If something goes wrong

- **"Saving is off" at login:** either the passphrase was wrong three times, or the Ventoy partition couldn't be mounted (check the Ventoy version, step 1 above). Your existing saves aren't touched. Reboot to try again. If the stick has no saves yet, you can instead run `sudo mount /mnt/ventoy` and then `altimit save --all` in a terminal.
- **The newest save is broken:** the restore falls back to the previous one automatically.
- **Power cut:** you lose whatever changed since the last save, at most 30 minutes. `git push` is still your real backup.

## Layout

- `build.sh`: builds the AUR apps, then runs `mkarchiso` for each image on the official `baseline` profile, with `profile/` and then `variants/<name>/` laid on top.
- `profile/packages.x86_64`: what both images install. `variants/<name>/packages`: what only that image installs. `aur-packages.txt`: the apps that come from the AUR.
- `profile/airootfs/` and `variants/<name>/airootfs/`: files copied into the system. The save tool is `usr/local/bin/altimit`.
- `profile/airootfs/usr/local/share/applications/`: apps hidden from the menu. To hide another, add `<name>.desktop` here containing `NoDisplay=true`; the name must match the one in `/usr/share/applications`.
- `test/altimit-selftest.sh`: checks save, restore, rotation and wrong-passphrase handling.
