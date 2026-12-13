# OUI firmware (ESP32 DevKit V1)

The first OUI is an ESP32 DevKit V1 running this sketch. It pairs with Starfall (Settings, then Pair with OUI), stays with you, and notices other OUIs nearby.

## Flash it

**PlatformIO (recommended)**
```sh
pip install platformio          # once
cd firmware/oui
pio run -t upload               # plug the board in over USB first
pio device monitor              # optional: watch what it's doing
```
If the upload hangs on `Connecting...`, hold the **BOOT** button until it starts writing.

**Arduino IDE**
1. Boards Manager: install **esp32 by Espressif** version 2.0.17, then pick **DOIT ESP32 DEVKIT V1**.
2. Library Manager: install **NimBLE-Arduino** version 2.2.3.
3. Open `src/main.cpp` (rename a copy to `oui.ino` in a folder called `oui`), then Upload.

## Use it
| The blue light | Means |
|---|---|
| Slow breathing | No owner yet. Open Starfall, Settings, Pair with OUI and tap it |
| Bright flash, then a long glow | Paired |
| Faint steady glow | Connected to your phone |
| A blip every 4 seconds | Paired, looking for your phone |
| Two quick pulses | Another OUI just came into range |
| Three warm pulses | A friend's OUI just came into range |
| A heartbeat that quickens | The nearest friend getting closer: one beat every 1.8 s at 20 m, a near-steady glow within a metre |

- **Tap BOOT** to wave at your phone (you get a "Your OUI says hi" toast).
- **Hold BOOT for 3 seconds** to forget its owner (four fast flashes), so another phone can pair with it.
- Unplug it, plug it back in: it still knows whose it is, and your phone reconnects on its own.

## Calibrate distance (once per board)
Put two OUIs exactly 1 m apart, open `pio device monitor` on one, type `c` and wait 5 seconds. It saves its signal at 1 m and starts advertising it, so phones and other boards turn its signal into metres properly. Type `d` any time to see the distance to every OUI it hears.

## Add a buzz (optional)
Wire a coin vibration motor to **GPIO 25** through a small NPN transistor (2N2222 or similar, 1 kΩ to the base, a diode across the motor) and every cue the app plays (mend, spark, clash, the pulse when someone's near) comes out of the motor as well as the light. Never drive a motor straight from the pin.

## How it talks
See the header of `src/main.cpp` and [docs/HARDWARE.md](../../docs/HARDWARE.md). The app side is `Starfall/Hardware/OUILink.swift`.
