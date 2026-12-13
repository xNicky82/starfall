// OUI v0: the Starfall pebble, prototyped on an ESP32 DevKit V1.
//
// What it does
//  - Advertises itself over Bluetooth LE so the Starfall app can find it ("Pair with OUI" in Settings).
//  - Remembers whose it is: the app writes an 8 byte owner token, kept in flash across power cycles.
//  - Once it belongs to someone, it advertises that token and listens for other OUIs nearby,
//    and tells the app about each one it hears (token + signal strength).
//  - Plays the app's vibration scores (mend, spark, clash, pulse...) on the blue LED, and on a
//    vibration motor too if you wire one to GPIO 25 (through a transistor, never straight to the pin).
//  - BOOT button: tap to wave at your phone, hold 3 seconds to forget its owner and pair again.
//
// Bluetooth layout (matches docs/HARDWARE.md and Starfall/Hardware/OUILink.swift)
//  Service   53544641-4c4c-0000-0000-000000000001
//  0002 Score      write             VibrationScore.encoded(): [u8 n] n x [u16 t_ms][u8 intensity][u8 sharpness][u16 dur_ms] LE
//  0004 Owner      write             8 byte owner token (all zeros from the owner = forget)
//  0005 Gesture    notify            0x01 = BOOT tapped
//  0006 Encounter  notify            [8 byte token][i8 rssi] for each OUI heard nearby
//  0007 Info       read              [u8 firmware version][u8 state] state: 0 free, 1 yours, 2 someone else's
//  0008 Friends    write             [u8 n] n x [8 byte owner token]: your friends' OUIs (up to 16, kept in flash)
//  Advertising: service UUID + short name "OUI". Scan response: name "OUI-XXXX" + manufacturer data
//  [0xFF 0xFF 'O' 'U' version][8 byte owner token][i8 signal at 1 m] (only once it has an owner).
//
// Firmware 2: friends and distance
//  - The app writes your friends' OUI tokens (0008). They're kept in flash, so the board knows its friends
//    with the phone switched off.
//  - Every board advertises its own signal strength at 1 m (calibrate with the serial command c), so whoever
//    hears it can turn signal into metres. Encounters (0006) now carry [8 token][i8 rssi][i8 signal at 1 m][u8 flags],
//    flags bit 0 = a friend. Older apps read the first 9 bytes as before.
//  - Signals are smoothed with a small Kalman filter, and friends are reported every 300 ms (others 1.5 s) so the
//    app's compass and distance stay live up close.
//  - A friend arriving gets its own greeting, and the heartbeat follows the nearest friend first: one beat every
//    1.8 s at 20 m, quickening to a near-steady glow within a metre. That works with or without the phone.

#include <Arduino.h>
#include <NimBLEDevice.h>
#include <Preferences.h>
#include <esp_system.h>

static const uint8_t FW_VERSION = 2;

#define SVC_UUID       "53544641-4c4c-0000-0000-000000000001"
#define SCORE_UUID     "53544641-4c4c-0000-0000-000000000002"
#define OWNER_UUID     "53544641-4c4c-0000-0000-000000000004"
#define GESTURE_UUID   "53544641-4c4c-0000-0000-000000000005"
#define ENCOUNTER_UUID "53544641-4c4c-0000-0000-000000000006"
#define INFO_UUID      "53544641-4c4c-0000-0000-000000000007"
#define FRIENDS_UUID   "53544641-4c4c-0000-0000-000000000008"

// Pins on the DevKit V1
static const int PIN_LED = 2;    // the blue on-board LED
static const int PIN_MOTOR = 25; // optional coin motor / LRA via a transistor
static const int PIN_BOOT = 0;   // the BOOT button, active low

static const int CH_LED = 0, CH_MOTOR = 1;

// ---------------------------------------------------------------- state

Preferences prefs;
uint8_t owner[8] = {0};
bool hasOwner = false;
volatile bool phoneConnected = false;
volatile bool claimed = false;          // this connection proved it is the owner
volatile bool advDirty = true;          // rebuild advertising on the next loop
volatile bool encounterSubscribed = false;
char deviceName[12] = "OUI";
int8_t txAt1m = -52;                     // this board's signal at 1 m, as another board hears it (serial c calibrates)
static const int MAX_FRIENDS = 16;
uint8_t friendTokens[MAX_FRIENDS][8];
int friendCount = 0;
portMUX_TYPE friendMux = portMUX_INITIALIZER_UNLOCKED;

NimBLEServer *server = nullptr;
NimBLECharacteristic *chrGesture = nullptr, *chrEncounter = nullptr, *chrInfo = nullptr;

// ---------------------------------------------------------------- vibration scores

struct Beat { uint16_t t; uint8_t intensity; uint8_t sharp; uint16_t dur; };
static const int MAX_BEATS = 48;
Beat beats[MAX_BEATS];
volatile int beatCount = 0;
volatile uint32_t scoreStart = 0;
volatile bool scorePending = false;
portMUX_TYPE scoreMux = portMUX_INITIALIZER_UNLOCKED;

// Queue a score. Called from the Bluetooth task and from the firmware itself.
void playScore(const uint8_t *d, size_t len) {
  if (len < 1) return;
  int n = min((int)d[0], MAX_BEATS);
  if ((size_t)(1 + n * 6) > len) n = (len - 1) / 6;
  portENTER_CRITICAL(&scoreMux);
  for (int i = 0; i < n; i++) {
    const uint8_t *b = d + 1 + i * 6;
    beats[i] = { (uint16_t)(b[0] | (b[1] << 8)), b[2], b[3], (uint16_t)(b[4] | (b[5] << 8)) };
  }
  beatCount = n;
  scorePending = true;
  portEXIT_CRITICAL(&scoreMux);
}

// A few patterns of its own (same wire format as the app).
void playLocal(std::initializer_list<Beat> list) {
  uint8_t buf[1 + MAX_BEATS * 6];
  int n = 0;
  for (const Beat &b : list) {
    if (n >= MAX_BEATS) break;
    uint8_t *p = buf + 1 + n * 6;
    p[0] = b.t & 0xff; p[1] = b.t >> 8; p[2] = b.intensity; p[3] = b.sharp; p[4] = b.dur & 0xff; p[5] = b.dur >> 8;
    n++;
  }
  buf[0] = n;
  playScore(buf, 1 + n * 6);
}
void patternPaired()    { playLocal({ {0, 255, 180, 0}, {140, 160, 120, 0}, {300, 120, 40, 700} }); }
void patternForgotten() { playLocal({ {0, 200, 255, 0}, {120, 200, 255, 0}, {240, 200, 255, 0}, {360, 200, 255, 0} }); }
void patternEncounter() { playLocal({ {0, 230, 60, 0}, {170, 150, 40, 0} }); }
void patternWave()      { playLocal({ {0, 180, 150, 0} }); }
void patternFriend()    { playLocal({ {0, 200, 90, 0}, {160, 200, 90, 0}, {320, 140, 40, 600} }); } // three warm pulses

// Brightness (0-255) the score wants right now, or -1 when it has finished.
int scoreLevel(uint32_t now) {
  if (beatCount == 0) return -1;
  uint32_t t = now - scoreStart;
  int level = 0;
  bool alive = false;
  for (int i = 0; i < beatCount; i++) {
    const Beat &b = beats[i];
    uint32_t len = b.dur > 0 ? b.dur : 70; // a transient tap is a short flash
    if (t < (uint32_t)b.t + len) alive = true;
    if (t >= b.t && t < (uint32_t)b.t + len) {
      int v = b.intensity;
      if (b.dur > 0) { // sustained: swell in and fade out softly
        float k = (float)(t - b.t) / len;
        v = (int)(v * (k < 0.15f ? k / 0.15f : k > 0.7f ? (1 - k) / 0.3f : 1));
      }
      level = max(level, v);
    }
  }
  return alive ? level : -1;
}

// ---------------------------------------------------------------- owner

void saveOwner() {
  prefs.putBytes("owner", owner, 8);
  prefs.putBool("has", hasOwner);
}

bool tokenIsZero(const uint8_t *t) {
  for (int i = 0; i < 8; i++) if (t[i]) return false;
  return true;
}

void forgetOwner() {
  memset(owner, 0, 8);
  hasOwner = false;
  claimed = false;
  saveOwner();
  advDirty = true;
  patternForgotten();
  Serial.println("[oui] owner forgotten, ready to pair");
}

void updateInfo() {
  uint8_t state = !hasOwner ? 0 : (claimed ? 1 : 2);
  uint8_t v[2] = { FW_VERSION, state };
  if (chrInfo) chrInfo->setValue(v, 2);
}

// ---------------------------------------------------------------- friends

bool isFriend(const uint8_t *token) {
  bool f = false;
  portENTER_CRITICAL(&friendMux);
  for (int i = 0; i < friendCount && !f; i++) f = memcmp(friendTokens[i], token, 8) == 0;
  portEXIT_CRITICAL(&friendMux);
  return f;
}
void saveFriends() {
  prefs.putUChar("nf", (uint8_t)friendCount);
  prefs.putBytes("friends", friendTokens, sizeof friendTokens);
}

// signal at distance: log-distance path loss, n = 2.2 (a room, a street, a person or two in the way)
float metresFrom(float rssi, int8_t tx) { return powf(10.0f, (tx - rssi) / 22.0f); }

// ---------------------------------------------------------------- encounters (other OUIs nearby)

// est/var: a one-dimensional Kalman filter on the signal. Bluetooth RSSI jumps 5 to 10 dB sample to sample;
// this keeps it steady without lagging when someone actually walks toward you.
struct Seen { uint8_t token[8]; int8_t rssi; int8_t tx; float est, var; bool friendly; uint32_t heard; uint32_t told; bool used; };
static const int MAX_SEEN = 24;
Seen seen[MAX_SEEN];
portMUX_TYPE seenMux = portMUX_INITIALIZER_UNLOCKED;
volatile bool newcomer = false;
volatile bool friendArrived = false;

void heard(const uint8_t *token, int rssi, int8_t tx) {
  bool friendly = isFriend(token);
  uint32_t now = millis();
  portENTER_CRITICAL(&seenMux);
  int slot = -1, oldest = 0;
  for (int i = 0; i < MAX_SEEN; i++) {
    if (seen[i].used && memcmp(seen[i].token, token, 8) == 0) { slot = i; break; }
    if (!seen[i].used && slot < 0) slot = -2 - i; // remember the first free slot
    if (seen[i].heard < seen[oldest].heard) oldest = i;
  }
  if (slot >= 0) {
    Seen &s = seen[slot];
    if (now - s.heard > 60000) { newcomer = true; if (friendly) friendArrived = true; } // back after a minute away counts as arriving again
    float dt = (now - s.heard) / 1000.0f;
    s.var += 0.8f + dt * 4.0f;                 // the longer since we heard it, the less we trust the old estimate
    float k = s.var / (s.var + 16.0f);         // measurement noise ~4 dB
    s.est += k * (rssi - s.est);
    s.var *= (1 - k);
    s.rssi = (int8_t)lroundf(s.est);
    s.tx = tx; s.friendly = friendly;
    s.heard = now;
  } else {
    int i = slot <= -2 ? -2 - slot : oldest;
    memcpy(seen[i].token, token, 8);
    seen[i].rssi = rssi; seen[i].est = rssi; seen[i].var = 16; seen[i].tx = tx; seen[i].friendly = friendly;
    seen[i].heard = now; seen[i].told = 0; seen[i].used = true;
    newcomer = true;
    if (friendly) friendArrived = true;
  }
  portEXIT_CRITICAL(&seenMux);
}

class ScanCallbacks : public NimBLEScanCallbacks {
  void onResult(const NimBLEAdvertisedDevice *d) override {
    if (!d->haveManufacturerData()) return;
    std::string m = d->getManufacturerData();
    if (m.size() < 13) return;
    const uint8_t *p = (const uint8_t *)m.data();
    if (p[0] != 0xFF || p[1] != 0xFF || p[2] != 'O' || p[3] != 'U') return;
    const uint8_t *token = p + 5;
    if (tokenIsZero(token) || (hasOwner && memcmp(token, owner, 8) == 0)) return;
    int8_t tx = m.size() >= 14 ? (int8_t)p[13] : -52;   // firmware 1 boards don't say; assume the default
    if (tx > -20 || tx < -100) tx = -52;
    heard(token, d->getRSSI(), tx);
  }
  void onScanEnd(const NimBLEScanResults &results, int reason) override {
    NimBLEDevice::getScan()->start(0, false, true); // keep listening, always
  }
} scanCallbacks;

// ---------------------------------------------------------------- Bluetooth callbacks

class ServerCallbacks : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer *s, NimBLEConnInfo &info) override {
    phoneConnected = true;
    claimed = false;
    updateInfo();
    Serial.printf("[oui] phone connected (%s)\n", info.getAddress().toString().c_str());
  }
  void onDisconnect(NimBLEServer *s, NimBLEConnInfo &info, int reason) override {
    phoneConnected = false;
    claimed = false;
    encounterSubscribed = false;
    updateInfo();
    advDirty = true; // advertise again
    Serial.printf("[oui] phone disconnected, reason %d\n", reason);
  }
} serverCallbacks;

class OwnerCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic *c, NimBLEConnInfo &info) override {
    NimBLEAttValue v = c->getValue();
    Serial.printf("[oui] owner write, %d bytes\n", (int)v.size());
    if (v.size() != 8) return;
    const uint8_t *t = v.data();
    if (tokenIsZero(t)) {               // the owner asks to be forgotten
      if (claimed) forgetOwner();
    } else if (!hasOwner) {             // first pairing
      memcpy(owner, t, 8);
      hasOwner = true;
      claimed = true;
      saveOwner();
      advDirty = true;
      patternPaired();
      Serial.println("[oui] paired");
    } else if (memcmp(owner, t, 8) == 0) { // the owner, coming back
      claimed = true;
      patternWave();
    } else if (claimed) {                // the owner hands it to someone else (the app's test friend uses this)
      memcpy(owner, t, 8);
      saveOwner();
      advDirty = true;
      patternPaired();
      Serial.println("[oui] handed over to a new owner");
    } else {
      claimed = false;                   // someone else's phone: keep the owner
      Serial.println("[oui] pairing refused: this OUI already has an owner (hold BOOT 3s to reset)");
    }
    updateInfo();
  }
} ownerCallbacks;

class FriendsCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic *c, NimBLEConnInfo &info) override {
    if (!claimed) return;                 // only the owner says who its friends are
    NimBLEAttValue v = c->getValue();
    if (v.size() < 1) return;
    int n = min((int)v.data()[0], MAX_FRIENDS);
    if ((int)v.size() < 1 + n * 8) n = (v.size() - 1) / 8;
    portENTER_CRITICAL(&friendMux);
    friendCount = n;
    for (int i = 0; i < n; i++) memcpy(friendTokens[i], v.data() + 1 + i * 8, 8);
    portEXIT_CRITICAL(&friendMux);
    saveFriends();
    Serial.printf("[oui] %d friends\n", n);
  }
} friendsCallbacks;

class ScoreCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic *c, NimBLEConnInfo &info) override {
    if (!claimed) return;
    NimBLEAttValue v = c->getValue();
    playScore(v.data(), v.size());
  }
} scoreCallbacks;

class EncounterCallbacks : public NimBLECharacteristicCallbacks {
  void onSubscribe(NimBLECharacteristic *c, NimBLEConnInfo &info, uint16_t subValue) override {
    encounterSubscribed = subValue != 0;
    if (encounterSubscribed) { // tell the phone about everyone already nearby
      portENTER_CRITICAL(&seenMux);
      for (int i = 0; i < MAX_SEEN; i++) seen[i].told = 0;
      portEXIT_CRITICAL(&seenMux);
    }
  }
} encounterCallbacks;

// ---------------------------------------------------------------- advertising

void startAdvertising() {
  NimBLEAdvertising *adv = NimBLEDevice::getAdvertising();
  adv->stop();

  NimBLEAdvertisementData ad;
  ad.setFlags(BLE_HS_ADV_F_DISC_GEN | BLE_HS_ADV_F_BREDR_UNSUP);
  ad.addServiceUUID(NimBLEUUID(SVC_UUID));
  ad.setName("OUI", false);
  adv->setAdvertisementData(ad);

  NimBLEAdvertisementData sr;
  sr.setName(deviceName, true);
  if (hasOwner) {
    uint8_t m[14] = { 0xFF, 0xFF, 'O', 'U', FW_VERSION };
    memcpy(m + 5, owner, 8);
    m[13] = (uint8_t)txAt1m;
    sr.setManufacturerData(std::string((const char *)m, sizeof m));
  }
  adv->setScanResponseData(sr);
  adv->enableScanResponse(true);
  adv->setMinInterval(160);  // 100 to 150 ms: often enough for a live distance, easy on the battery
  adv->setMaxInterval(240);
  adv->start();
}

// ---------------------------------------------------------------- setup and loop

void setup() {
  Serial.begin(115200);
  delay(200);

  ledcSetup(CH_LED, 5000, 8);   ledcAttachPin(PIN_LED, CH_LED);
  ledcSetup(CH_MOTOR, 200, 8);  ledcAttachPin(PIN_MOTOR, CH_MOTOR);
  pinMode(PIN_BOOT, INPUT_PULLUP);

  prefs.begin("oui", false);
  hasOwner = prefs.getBool("has", false);
  if (hasOwner) prefs.getBytes("owner", owner, 8);
  friendCount = min((int)prefs.getUChar("nf", 0), MAX_FRIENDS);
  if (friendCount) prefs.getBytes("friends", friendTokens, sizeof friendTokens);
  txAt1m = (int8_t)prefs.getChar("tx", -52);

  // Give the radio its own locally administered address. iPhones cache a device's Bluetooth layout by
  // address, so a board that ran some other Bluetooth sketch before would otherwise look like that old
  // sketch to iOS ("That doesn't look like an OUI"). Bump OUI_ADDR_EPOCH if the layout ever changes.
  {
    const uint8_t OUI_ADDR_EPOCH = 1;
    uint8_t base[6];
    esp_efuse_mac_get_default(base);
    base[0] = (uint8_t)(((base[0] ^ (OUI_ADDR_EPOCH << 2)) | 0x02) & 0xFE); // local, unicast
    esp_base_mac_addr_set(base);
  }

  uint64_t mac = ESP.getEfuseMac();
  snprintf(deviceName, sizeof deviceName, "OUI-%02X%02X", (uint8_t)(mac >> 32), (uint8_t)(mac >> 40));

  NimBLEDevice::init(deviceName);
  NimBLEDevice::setPower(9); // dBm: comfortably across a room

  server = NimBLEDevice::createServer();
  server->setCallbacks(&serverCallbacks);
  server->advertiseOnDisconnect(false); // the loop restarts advertising with fresh data

  NimBLEService *svc = server->createService(SVC_UUID);
  svc->createCharacteristic(SCORE_UUID, NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_NR)->setCallbacks(&scoreCallbacks);
  svc->createCharacteristic(OWNER_UUID, NIMBLE_PROPERTY::WRITE)->setCallbacks(&ownerCallbacks);
  chrGesture = svc->createCharacteristic(GESTURE_UUID, NIMBLE_PROPERTY::NOTIFY);
  chrEncounter = svc->createCharacteristic(ENCOUNTER_UUID, NIMBLE_PROPERTY::NOTIFY);
  chrEncounter->setCallbacks(&encounterCallbacks);
  chrInfo = svc->createCharacteristic(INFO_UUID, NIMBLE_PROPERTY::READ);
  svc->createCharacteristic(FRIENDS_UUID, NIMBLE_PROPERTY::WRITE)->setCallbacks(&friendsCallbacks);
  updateInfo();
  svc->start();
  // Start the GATT server now, before any scanning. NimBLE can't (re)build its service table while a
  // scan is running, and if that happens the phone connects to a board with no OUI service on it.
  server->start();
  advDirty = false;
  startAdvertising();
  Serial.printf("[oui] gatt ready, owner %s\n", hasOwner ? "set" : "empty");

  NimBLEScan *scan = NimBLEDevice::getScan();
  scan->setScanCallbacks(&scanCallbacks, true);
  scan->setActiveScan(true); // the token lives in the scan response
  scan->setInterval(160);
  scan->setWindow(80);       // listen half the time: fresh signals for distance, still room for the phone link
  scan->setMaxResults(0);    // don't keep results, the callback handles each one
  // listening for other OUIs starts a moment later, once the server and advertising have settled

  Serial.printf("[oui] %s ready at %s, %s\n", deviceName, NimBLEDevice::getAddress().toString().c_str(),
                hasOwner ? "paired" : "waiting to pair");
}

void loop() {
  uint32_t now = millis();

  static bool scanning = false;
  if (!scanning && now > 1500) { scanning = NimBLEDevice::getScan()->start(0, false, true); }

  // serial console: s = status, f = forget owner, r = restart
  while (Serial.available()) {
    char c = Serial.read();
    if (c == 's') Serial.printf("[oui] %s owner:%s phone:%s claimed:%s nearby:%d\n", deviceName, hasOwner ? "yes" : "no",
                                phoneConnected ? "yes" : "no", claimed ? "yes" : "no",
                                [] { int n = 0; for (int i = 0; i < MAX_SEEN; i++) if (seen[i].used && millis() - seen[i].heard < 30000) n++; return n; }());
    if (c == 'f') { forgetOwner(); updateInfo(); }
    if (c == 'd') { // distances to everyone heard in the last 10 s
      for (int i = 0; i < MAX_SEEN; i++) if (seen[i].used && millis() - seen[i].heard < 10000)
        Serial.printf("[oui] %02x%02x.. %s %d dBm ~%.1f m\n", seen[i].token[0], seen[i].token[1], seen[i].friendly ? "friend" : "other",
                      seen[i].rssi, metresFrom(seen[i].est, seen[i].tx));
    }
    if (c == 'c') { // calibrate: put another OUI exactly 1 m away, send c, wait 5 s
      Serial.println("[oui] calibrating against the nearest OUI at 1 m...");
      float sum = 0; int n = 0; uint32_t until = millis() + 5000;
      while (millis() < until) {
        int best = -127;
        portENTER_CRITICAL(&seenMux);
        for (int i = 0; i < MAX_SEEN; i++) if (seen[i].used && millis() - seen[i].heard < 1000 && seen[i].rssi > best) best = seen[i].rssi;
        portEXIT_CRITICAL(&seenMux);
        if (best > -100) { sum += best; n++; }
        delay(100);
      }
      if (n > 10) { txAt1m = (int8_t)lroundf(sum / n); prefs.putChar("tx", txAt1m); advDirty = true; Serial.printf("[oui] signal at 1 m: %d dBm (saved)\n", txAt1m); }
      else Serial.println("[oui] couldn't hear another OUI; try again");
    }
    if (c == 'r') ESP.restart();
  }

  if (advDirty) { advDirty = false; startAdvertising(); }

  // BOOT button: tap to wave, hold 3 seconds to forget the owner
  static uint32_t downAt = 0;
  static bool down = false, held = false;
  bool pressed = digitalRead(PIN_BOOT) == LOW;
  if (pressed && !down) { down = true; held = false; downAt = now; }
  if (pressed && down && !held && now - downAt > 3000) { held = true; forgetOwner(); updateInfo(); }
  if (!pressed && down) {
    down = false;
    if (!held && now - downAt > 30) {
      patternWave();
      if (phoneConnected && claimed && chrGesture) { uint8_t g = 0x01; chrGesture->setValue(&g, 1); chrGesture->notify(); }
    }
  }

  // tell the phone who is around, each OUI at most every 1.5 s
  if (newcomer) { newcomer = false; if (hasOwner) { if (friendArrived) patternFriend(); else patternEncounter(); } friendArrived = false; }
  if (phoneConnected && claimed && encounterSubscribed && chrEncounter) {
    for (int i = 0; i < MAX_SEEN; i++) {
      uint8_t msg[11];
      bool send = false;
      portENTER_CRITICAL(&seenMux);
      Seen &s = seen[i];
      if (s.used && now - s.heard < 10000 && now - s.told > (s.friendly ? 300u : 1500u)) {
        memcpy(msg, s.token, 8); msg[8] = (uint8_t)s.rssi; msg[9] = (uint8_t)s.tx; msg[10] = s.friendly ? 1 : 0;
        s.told = now; send = true;
      }
      portEXIT_CRITICAL(&seenMux);
      if (send) { chrEncounter->setValue(msg, 11); chrEncounter->notify(); }
    }
  }

  // light: a score when one is playing, otherwise a quiet idle that says what state it's in
  if (scorePending) { portENTER_CRITICAL(&scoreMux); scorePending = false; scoreStart = now; portEXIT_CRITICAL(&scoreMux); }
  int level = scoreLevel(now);
  int motor = level > 0 ? level : 0;
  if (level < 0) {
    // the nearest OUI sets a heartbeat: slow when it's across the room, quick when it's right beside you
    // the nearest friend sets the heartbeat (anyone else only if no friend is around)
    float nearM = 1e9f; bool friendNear = false;
    portENTER_CRITICAL(&seenMux);
    for (int i = 0; i < MAX_SEEN; i++) {
      if (!seen[i].used || now - seen[i].heard > 4000) continue;
      float m = metresFrom(seen[i].est, seen[i].tx);
      if ((seen[i].friendly && (!friendNear || m < nearM)) || (!friendNear && !seen[i].friendly && m < nearM)) { nearM = m; friendNear = seen[i].friendly; }
    }
    portEXIT_CRITICAL(&seenMux);
    static uint32_t beatAt = 0;
    if (hasOwner && nearM < 40) {
      float k = constrain(1.0f - log10f(max(nearM, 0.5f) / 0.5f) / log10f(40.0f), 0.0f, 1.0f); // 0.5 m touching .. 20 m far
      uint32_t period = (uint32_t)(1800 - 1650 * k);                      // 1.8 s .. 150 ms
      if (now - beatAt > period) beatAt = now;
      uint32_t in = now - beatAt;
      level = in < 60 ? (int)(90 + 165 * k) : (k > 0.85f ? 25 : 0);       // touching: it stays lit between beats
    }
    else if (!hasOwner) level = (int)(70 * (0.5f - 0.5f * cosf(now / 2400.0f * 2 * PI)));     // breathing: pair me
    else if (phoneConnected) level = 10;                                                  // a low glow: with you
    else level = (now % 4000) < 60 ? 120 : 0;                                             // a blip: looking for you
    if (!scorePending) beatCount = 0;
  }
  ledcWrite(CH_LED, level);
  ledcWrite(CH_MOTOR, motor);

  delay(10);
}
