# Installing DuoDeck

DuoDeck runs from a microSD card in an Anbernic RG DS. The handheld's Android stays on its internal storage unchanged:
take the card out and the RG DS starts Android again.

DuoDeck is an alpha. Read the [release notes](https://github.com/Producdevity/duodeck/releases) for what works before
you start.

## What you need

- An Anbernic RG DS, charged.
- A microSD card of 32 GB or more. Everything on it is erased. DuoDeck keeps up to 12 GB for the system and gives the
  rest to Steam, games and saves; 64 GB or more is a good size.
- A computer with a microSD card reader (macOS, Windows or Linux).
- A Wi-Fi network with a password, or an open one. Networks that need a sign-in page (hotels, trains) or a user name
  (company, university) do not work for the first start.
- A Steam account. With Steam Guard, keep your phone or email at hand.

## 1. Download

On the [releases page](https://github.com/Producdevity/duodeck/releases), download from the newest release:

- `duodeck-<version>-anbernic-rg-ds.img.xz`, the card image (about 1 GB). Do not unpack it: the tools below read it as
  it is.
- `SHA256SUMS`.

## 2. Check the download

Compare the code this prints with the line for the `.img.xz` file in `SHA256SUMS`. If they differ, download again.

- macOS: `shasum -a 256 duodeck-*-anbernic-rg-ds.img.xz`
- Windows (PowerShell): `Get-FileHash .\duodeck-*-anbernic-rg-ds.img.xz`
- Linux: `sha256sum --ignore-missing -c SHA256SUMS` prints `OK` when it matches.

## 3. Write the card

Each way erases the whole card.

### balenaEtcher (macOS, Windows, Linux)

1. Install [balenaEtcher](https://etcher.balena.io/).
2. **Flash from file**: the `.img.xz` file.
3. **Select target**: your microSD card (check the size so you do not pick another disk).
4. **Flash!** Etcher writes the card and then checks it.

### Raspberry Pi Imager (macOS, Windows, Linux)

1. Install [Raspberry Pi Imager](https://www.raspberrypi.com/software/).
2. **Choose Device**: **No filtering**. **Choose OS**: scroll to **Use custom** and pick the `.img.xz` file.
3. **Choose Storage**: your microSD card. **Next**.
4. Answer **No** when it offers OS customisation settings (they are for Raspberry Pi OS), then **Yes** to erase the card.

### dd (macOS and Linux)

`dd` overwrites whatever disk you name, without asking. macOS needs `xz` (`brew install xz`):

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

Your computer may show a drive called **DUODECK** and complain about a second part of the card it cannot read: that is
DuoDeck's Linux system. On Windows click **Cancel** when it offers to format; on macOS click **Ignore**. Never format it.

Optional, before you take the card out (then eject it):

- **Wi-Fi from the computer.** On the DUODECK drive, copy `wifi.txt.example` to `wifi.txt` and fill in `ssid=` and `psk=`.
  DuoDeck connects on the first start and deletes the file. Without it you choose the network on the handheld (step 5).
- **SSH**, for developers: put your public key in a file called `authorized_keys` on the DUODECK drive. DuoDeck adds it
  for `root` on the next start, deletes the file and starts the SSH server; the handheld then answers as
  `duodeck.local`. There is no password login. Without a key, SSH stays off.

## 4. First start

Switch the RG DS off, put the card in its microSD slot and hold the power button until the screen lights up. The first
start takes longer than later ones (DuoDeck makes the rest of the card usable and sets itself up). The screens can stay
dark or show text; wait at least two minutes before you assume something is wrong.

## 5. Wi-Fi

If DuoDeck is not online yet, the top screen shows **Connect to Wi-Fi** with the networks it finds. A USB Ethernet
adapter also works: plug it in and this step is skipped.

- Choose a network with the D-pad and **A**, or tap it. **Y** or **Refresh** looks again. **Other network** is for a
  hidden network.
- On the on-screen keyboard: D-pad moves, **A** types, **B** deletes, **X** switches case, **Y** shows or hides the
  password, **Start** connects. Tapping works too. **B** on an empty field goes back to the list.
- A wrong password is reported and you can try again.

If the signal drops while joining, NetworkManager can stop retrying that network. `duodeck-wifi-retry.timer` then
reconnects once a minute while Wi-Fi is on and the network may autoconnect; a network you disconnected yourself is left
alone. Adapted from MicroDeck's `mdeck-wifi-retry` ([SteamOSXX](https://github.com/xXJSONDeruloXx/SteamOSXX) commit
`bd07dc7`, by XxJSONDeruloxX).

## 6. Steam download

Once online, the screen shows **Downloading Steam**. DuoDeck downloads Valve's Steam client from Steam's own servers
(about 350 MB, about 930 MB on the card); keep the handheld on. Steam then starts by itself. If the download fails,
**Steam could not be downloaded** shows the reason; **Try again** retries and **Wi-Fi** goes back to the network list.

## 7. Sign in to Steam

On the top screen, scan the QR code with the Steam Mobile App, or sign in with account name and password on Steam's
on-screen keyboard. With Steam Guard, approve in the app or enter the emailed code. From then on DuoDeck starts straight
into Steam.

## Using DuoDeck

- **Buttons.** The RG DS works as a Steam Deck controller, with buttons by position as on an Xbox controller (bottom face
  button **A**, right **B**, left **X**, top **Y**). The key at the bottom left of the controls is Steam's **Steam**
  button (main menu); the one at the bottom right opens **Quick Access**. While a PortMaster port runs, pressing both
  sends the port's own menu key instead ([the port menu chord](portmaster.md#the-port-menu-chord)).
- **Bottom screen.** Five tabs: Home (status, current game, downloads), Performance (CPU, GPU, frame rate, power
  profile), Controls (brightness, volume, screenshot, stick calibration), Trackpads (the Deck's two trackpads) and
  DuoDeck (system and emulator updates, artwork). See [bottom-screen.md](bottom-screen.md).
- **Wi-Fi later.** Steam's Settings > Internet.
- **Switching off.** **Steam** button, then Power > Shut Down.
- **Games.** Steam runs Windows games through Proton and x86 Linux games through Valve's FEX. Light 2D and older 3D
  games run; most recent 3D games do not. The release notes list what was tried.

## Updating

Releases after v0.1.3 update themselves from the DuoDeck page of the bottom screen, keeping games, saves and settings
([updates.md](updates.md)). A card written from v0.1.3 or earlier needs the new image written once as above, which
**erases everything on it**, including Steam, your games and local saves (Steam Cloud saves stay online).

## Help and logs

- About three minutes after every start, DuoDeck writes `bootlog.txt` (that start's system log) to the card's DUODECK
  drive. Read it on your computer to see why the network or Steam did not come up.
- Report problems on the [issue tracker](https://github.com/Producdevity/duodeck/issues) with the release you flashed,
  what you did and saw, and `bootlog.txt`. It contains your Wi-Fi network's name and your device's addresses but no
  passwords; check it before you post it.
