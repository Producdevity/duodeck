# DuoDeck

A SteamOS-style Linux for the Anbernic RG DS. The goal: boot into Steam's Big Picture, run lightweight
Windows games through Proton and FEX, and put the second screen to work.

The RG DS has an RK3568 (four Cortex-A55 cores, Mali-G52), 3 GB of RAM and two 640x480 touchscreens.
[SteamOSXX](https://github.com/xXJSONDeruloXx/SteamOSXX) showed that Valve's arm64 Steam client and
lightweight games run on a 1 GB H700 handheld; DuoDeck starts from that work.

## Status

Hardware bring-up. Nothing to install yet.

## Layout

- `devices/<vendor>-<model>/`: everything specific to one handheld. The RG DS is the only device for now;
  [its notes](devices/anbernic-rg-ds/README.md) list the hardware as measured.

## Credits

DuoDeck builds on [SteamOSXX](https://github.com/xXJSONDeruloXx/SteamOSXX) (GPL-3.0) by xXJSONDeruloXx.
Files taken from it keep their original notices.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
