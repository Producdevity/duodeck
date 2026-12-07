# Installing DuoDeck

DuoDeck runs from a microSD card in an Anbernic RG DS. The handheld's own Android stays on its internal storage and
is not changed: take the card out and the RG DS starts Android again.

DuoDeck is an alpha. Read the [release notes](https://github.com/Producdevity/duodeck/releases) for what works and
what does not before you start.

## What you need

- An Anbernic RG DS, charged.
- A microSD card of 16 GB or more. Everything on it is erased. DuoDeck keeps up to 8 GB of it for the system and
  gives the rest to Steam, games and saves, so a bigger card holds more games; 64 GB or more is a good size.
- A computer with a microSD card reader (macOS, Windows or Linux).
- A Wi-Fi network with a password, or an open one. Networks that need a sign-in page (hotels, trains) or a user name
  (company or university networks) do not work for the first start.
- A Steam account. If it has Steam Guard, keep your phone or email at hand to approve the sign-in.

## 1. Download

On the [releases page](https://github.com/Producdevity/duodeck/releases), open the newest release and download two
files from its Assets list:

- `duodeck-<version>-anbernic-rg-ds.img.xz`, the card image (about 1 GB);
- `SHA256SUMS`, the checksums.

Do not unpack the `.img.xz` file: the flashing tools below read it as it is.

## 2. Check the download

This makes sure the file arrived complete. Run the command in the folder you downloaded to, and compare the long
code it prints with the line for the `.img.xz` file in `SHA256SUMS` (open that file in any text editor). They must
be the same; if not, download the image again.

- macOS (Terminal): `shasum -a 256 duodeck-*-anbernic-rg-ds.img.xz`
- Windows (PowerShell): `Get-FileHash .\duodeck-*-anbernic-rg-ds.img.xz`
- Linux: `sha256sum --ignore-missing -c SHA256SUMS` prints `OK` when it matches.

## 3. Write the card

Pick one of the three ways. Each erases the whole card.

### balenaEtcher (macOS, Windows, Linux)

1. Install [balenaEtcher](https://etcher.balena.io/) and start it.
2. **Flash from file**: choose the `.img.xz` file.
3. **Select target**: choose your microSD card. Check the size so you do not pick another disk.
4. **Flash!** Your computer asks for your password. Etcher writes the card and then checks it.

### Raspberry Pi Imager (macOS, Windows, Linux)

1. Install [Raspberry Pi Imager](https://www.raspberrypi.com/software/) and start it.
2. **Choose Device**: pick **No filtering**.
3. **Choose OS**: scroll down to **Use custom** and choose the `.img.xz` file.
4. **Choose Storage**: choose your microSD card.
5. **Next**. When it asks whether to apply OS customisation settings, choose **No**: those settings are for Raspberry
   Pi OS, not DuoDeck. Confirm with **Yes** to erase the card.

### dd (macOS and Linux, command line)

Only use this if you are comfortable with it: `dd` overwrites whatever disk you name, without asking.

macOS needs `xz`, for example from Homebrew (`brew install xz`):

```bash
diskutil list                      # find the card, e.g. /dev/disk4 (external, physical)
diskutil unmountDisk /dev/disk4
xz -dc duodeck-*-anbernic-rg-ds.img.xz | sudo dd of=/dev/rdisk4 bs=4m
diskutil eject /dev/disk4
```

Linux:

```bash
lsblk                              # find the card, e.g. /dev/sdX or /dev/mmcblk0
xzcat duodeck-*-anbernic-rg-ds.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress
```

### After writing

Your computer may now show a drive called **DUODECK**, and may also complain about a second part of the card it
cannot read. That second part is DuoDeck's Linux system. On Windows, click **Cancel** when it offers to format the
disk; on macOS, click **Ignore**. Never format it.

Optional, before you take the card out:

- **Wi-Fi from the computer.** On the DUODECK drive, copy `wifi.txt.example` to `wifi.txt`, open it in a text editor and
  fill in your network's name after `ssid=` and its password after `psk=`. DuoDeck connects to it on the first start
  and then deletes the file. Without it, you choose the network on the handheld (step 5).
- **SSH**, for developers: put your public key in a file called `authorized_keys` on the DUODECK drive. DuoDeck adds it
  for the `root` user on the next start, deletes the file and starts the SSH server; the handheld then answers as
  `duodeck.local`. There is no password login. Without a key, SSH stays off.

Eject the card before you remove it.

## 4. First start

1. Switch the RG DS off. Put the card in its microSD slot.
2. Hold the power button until the screen lights up.
3. The first start takes longer than later ones: DuoDeck makes the rest of the card usable for Steam and games and
   sets itself up. The screens can stay dark or show text for a while; wait at least two minutes before you assume
   something is wrong.

## 5. Wi-Fi

If DuoDeck is not online yet, the top screen shows **DuoDeck setup** and **Connect to Wi-Fi** with the networks it
finds.

- Choose your network with the D-pad and press **A**, or tap it on the screen. **Y** or **Refresh** looks again.
  **Other network** at the bottom of the list is for a network that does not broadcast its name.
- Type the password on the on-screen keyboard: the D-pad moves, **A** types, **B** deletes, **X** switches between
  lower and upper case, **Y** shows or hides the password, and **Start** connects. You can also tap the keys and the
  field. **B** on an empty field goes back to the list.
- If the password is wrong, the screen says so and you can try again.

A USB Ethernet adapter also works: plug it in and DuoDeck skips this step.

If the signal drops while DuoDeck is joining a network, NetworkManager can stop retrying that network. A timer
(`duodeck-wifi-retry.timer`) then reconnects once a minute while Wi-Fi is on and the network is still allowed to
autoconnect. A network you disconnected yourself is left alone. Adapted from MicroDeck's `mdeck-wifi-retry`
([SteamOSXX](https://github.com/xXJSONDeruloXx/SteamOSXX) commit `bd07dc7`, by XxJSONDeruloxX).

## 6. Steam download

Once online, the screen shows **Downloading Steam** with a progress bar. DuoDeck downloads Valve's Steam client from
Steam's own servers (about 350 MB, which becomes about 930 MB on the card). This takes a few minutes; keep the
handheld switched on. Steam then starts by itself.

If the download fails, **Steam could not be downloaded** shows the reason. **Try again** retries; **Wi-Fi** goes back
to the network list.

## 7. Sign in to Steam

Steam shows its sign-in screen on the top screen. Either:

- scan the QR code with the Steam Mobile App on your phone; or
- choose to sign in with your account name and password, typed on Steam's on-screen keyboard.

If your account uses Steam Guard, approve the sign-in in the app or enter the code from your email. Steam then opens
its home screen. From now on, DuoDeck starts straight into Steam.

## Using DuoDeck

- **Buttons.** The RG DS works as a Steam Deck controller. The buttons work by position, as on an Xbox controller:
  the bottom face button is **A**, the right one **B**, the left one **X** and the top one **Y**. The key at the bottom
  left of the controls is Steam's **Steam** button (main menu); the one at the bottom right opens **Quick Access**.
  While a PortMaster port runs, pressing both together sends the port's own menu key instead (see
  [portmaster.md](portmaster.md#the-port-menu-chord)).
- **Bottom screen.** While Steam runs, the bottom screen shows seven pages, chosen by tapping the tabs along its bottom
  edge: Status (clock, battery, Wi-Fi), Playing (the current game), Perf (CPU, GPU and frame rate), Downloads,
  Controls (brightness, volume, screenshot, performance overlay), Trackpads, which turns the bottom screen into the
  Steam Deck's two trackpads, and DuoDeck (power profile and emulator updates). See [bottom-screen.md](bottom-screen.md).
- **Wi-Fi later.** Steam's own Settings > Internet lists and joins networks.
- **Switching off.** Press the **Steam** button, then Power > Shut Down.
- **Games.** Steam runs Windows games through Proton and x86 Linux games through Valve's FEX. The RG DS is a small
  handheld: light 2D and older games run, most recent 3D games do not. The release notes list what was tried.

## Updating

There is no update button yet. A new DuoDeck version means writing the new image to the card as above, which
**erases everything on it**, including Steam, your games and local saves. Games with Steam Cloud keep their saves
online. Later versions will update in place.

## Help and logs

- About three minutes after every start, DuoDeck writes `bootlog.txt` to the card's DUODECK drive: the system log of
  that start. Put the card in your computer to read it; it shows why the network or Steam did not come up.
- Report problems on the [issue tracker](https://github.com/Producdevity/duodeck/issues). Say which release you
  flashed, what you did and what you saw, and attach `bootlog.txt`. It contains your Wi-Fi network's name and your
  device's addresses but no passwords; check it before you post it.
