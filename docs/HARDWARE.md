# Starfall Hardware: draft

The app is built so the phone is only a stand-in. Anything that implements
`ResonanceOutput` can make a person *feel* a meeting.

## Pebble (v0 concept)
- MCU with BLE: nRF52840 or ESP32-C3/S3 (we have C3 SuperMinis on the bench)
- LRA haptic + DRV2605L driver (real-time playback mode for intensity/sharpness)
- RGB ring (WS2812 / SK6812 mini) showing the aura colours, no screen
- LiPo + charger, capacitive touch or a single slide/rotary switch (slide, never tap)

## OUI v0 (running now)
An ESP32 DevKit V1 with `firmware/oui`. See [firmware/oui/README.md](../firmware/oui/README.md) to flash it.

## BLE GATT (live in OUI v0)
Service `STARFALL` `53544641-4c4c-0000-0000-000000000001`

| Char | UUID suffix | Props | Payload |
|---|---|---|---|
| Score | `…0002` | write, write without response | `VibrationScore.encoded()`: `[u8 n]` then n × `[u16 t_ms][u8 intensity][u8 sharpness][u16 dur_ms]` LE |
| Owner | `…0004` | write | 8 byte owner token. First write claims the OUI, the same token reconnects, all zeros from the owner forgets |
| Gesture | `…0005` | notify | `0x01` BOOT tapped |
| Encounter | `…0006` | notify | `[8 byte token][i8 rssi]` for each other OUI heard, at most every 1.5 s each |
| Info | `…0007` | read | `[u8 firmware version][u8 state]`: 0 free, 1 yours, 2 someone else's |
| Friends | `…0008` | write | `[u8 n]` then n × 8 byte owner tokens: your friends' OUIs (firmware 2, kept in flash) |

Firmware 2: Encounter is `[8 token][i8 rssi][i8 signal at 1 m][u8 flags]` (flags bit 0 = friend), friends every 300 ms. The scan response's manufacturer data ends with the board's own `i8` signal at 1 m.

Advertising carries the service UUID and the short name `OUI`. The scan response carries `OUI-XXXX` and, once owned,
manufacturer data `[0xFF 0xFF 'O' 'U' version][8 byte owner token]`, which is how OUIs find each other.
Aura (`…0003`, 3 × RGB) is reserved for the RGB ring.

## Phone-less matching (later)
Pebbles advertise an ephemeral token. Resonance is computed server-side or
on-device from pre-synced, consented profiles. RSSI drives the "approach" pulse
(`VibrationScore.pulse`), and the meeting score plays on both pebbles at once.
