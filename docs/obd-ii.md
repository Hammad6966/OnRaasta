# M-09 OBD-II integration and M27 panel

Open **Driver Profile → Settings → OBD-II diagnostics** while parked. Tap **Scan for adapters** and choose your own adapter. Use **Adapter and alerts** to select a BLE UART preset or enter the service, write and notify UUIDs provided by its manufacturer. **Read stored codes** requests the vehicle's current stored OBD-II codes. Roadside assistance and breakdown reporting work independently of this panel.

## BLE and permissions

- The module uses `flutter_blue_plus` 1.36.8 (BSD-3-Clause). The app supports Android and iOS for this feature. The adapter must expose a connectable BLE GATT serial service, a writable characteristic and a notifying or indicating characteristic. Write and notify may use the same characteristic. Bluetooth Classic SPP and Wi-Fi adapters are unsupported. [Package documentation and license](https://pub.dev/packages/flutter_blue_plus/versions/1.36.8).
- Presets cover FFE UART (service `FFE0`, write and notify `FFE1`) and Nordic UART (service `6E400001-…`, write `6E400002-…`, notify `6E400003-…`). They are starting configurations. Use the adapter's documented UUIDs if discovery fails. Profiles and thresholds are applied for the current panel visit.
- On Android 12 or later, explicit discovery requests Nearby devices permissions for scanning and connecting. The BLE scan uses `neverForLocation`. Older Android versions use legacy Bluetooth permissions and may require foreground Location permission and enabled location services for discovery. On iOS, allow Bluetooth access when prompted. The panel requests no background scan or location permissions. [Android Bluetooth permissions](https://developer.android.com/develop/connectivity/bluetooth/bt-permissions).
- Discovery lasts up to 10 seconds after the OS starts scanning. The transport connects only to the selected result, discovers GATT services and subscribes to adapter notifications. The ELM327 channel sends a fixed read-only allowlist, allows a single request in flight and joins notification fragments until the `>` prompt. A timed-out channel is closed so a late reply cannot be assigned to another request.
- The Riverpod controller waits three seconds after each read cycle, pauses that schedule during a code read, clears data when disconnected and ends the session when the panel is left or the app is backgrounded. Reconnection requires an explicit selection. Readings, adapter discoveries and codes are kept in memory. There is no upload or persistent telemetry history.

## Commands and interpretation

| Request | Purpose and conversion |
| --- | --- |
| `ATZ`, `ATE0`, `ATL0`, `ATS0`, `ATH0`, `ATSP0` | Reset the adapter, disable response echo/linefeeds/spaces/headers and select the vehicle protocol automatically |
| `0100`, `0120`, `0140` | Read supported-PID bitmaps, following advertised continuation bits |
| `010C` | Engine speed in rpm = (256 × A + B) / 4 |
| `010D` | Vehicle speed in km/h = A |
| `0105` | Coolant temperature in °C = A − 40 |
| `0142` | Control module voltage in V = (256 × A + B) / 1000 |
| `ATRV` | Adapter-measured supply voltage if control module voltage is unavailable. Adapter calibration and voltage drop can affect this reading |
| `ATDPN`, `03` | Identify the selected protocol and read stored codes. CAN uses a count byte. Legacy responses use code pairs with zero padding |

The parser supports standard headerless ELM replies, standard legacy headers, CAN ISO-TP headers and ELM-numbered CAN segments. Live signals use the first complete matching response when multiple ECUs reply. Stored codes are combined and deduplicated. A valid zero is distinct from unavailable or unsupported data. An unsupported or unrecognized protocol can leave codes unavailable. Manufacturer-specific diagnostics, pending and permanent DTC modes, code clearing, ECU programming and actuator controls are outside this panel. [ELM327 documentation](https://www.elmelectronics.com/wp-content/uploads/2017/04/ELM327L_DSB.pdf#page=36) · [Mode 01 reference](https://www.obdsol.com/knowledgebase/obd-software-development/reading-real-time-data/) · [PID conversion reference](https://cdn.senquip.com/wp-content/uploads/2024/08/13083857/APN0035-Rev-1.0-Reading-OBD-from-a-Light-Vehicle.pdf#page=3).

The local `mobile/assets/dtc_codes.json` contains seven independently worded descriptions for verified generic codes. Unknown codes remain visible with guidance to consult vehicle-specific diagnostics. Sources by entry are [P0087, P0171, P0172 and P0300](https://static.nhtsa.gov/odi/tsbs/2024/MC-11010874-0001.pdf#page=2), [P0133](https://static.nhtsa.gov/odi/tsbs/2012/MC-10122812-9999.pdf#page=160), and [P0174 and P0308](https://static.nhtsa.gov/odi/tsbs/2022/MC-10227742-9999.pdf#page=2).

Default alerts show coolant at or above **110 °C** and measured voltage below **11.5 V**. These are adjustable indicative values. Vehicle specifications, ignition state, starting load and charging state affect interpretation. Codes indicate reported conditions that require assessment. The absence of codes or alerts does not establish roadworthiness.

## Verification

`mobile/test/obd_test.dart` uses deterministic transport fixtures and drives the same command, parser, controller and UI path. The fixture override explicitly labels the dashboard **SIMULATED**. The normal driver app has no demo toggle. From `mobile/`:

```powershell
flutter test --no-pub --reporter expanded test/obd_test.dart
flutter analyze --no-pub --no-fatal-infos lib/services/obd_protocol.dart lib/services/obd_ble.dart lib/providers/obd_controller.dart lib/features/user/obd_panel_screen.dart lib/features/user/user_profile_screen.dart lib/main.dart test/obd_test.dart
```

### Deferred physical-device checklist

1. Use an authorized, parked OBD-II vehicle and record the BLE adapter make, firmware, platform and documented UART UUIDs. Verify fresh permission prompts, denied permissions and Bluetooth-off recovery. Check Nearby devices on Android 12+ and Location on an older Android device or Bluetooth authorization on iOS where available.
2. Verify the adapter appears in an explicit scan, confirm the correct UART preset or custom profile, and check that an incorrect profile fails cleanly. Compare readings and stored codes with a trusted scan tool under matching vehicle conditions.
3. Confirm speed reads zero when stationary. Check RPM with the engine off and at idle, coolant temperature, and voltage source labels. Check ignition-off and unsupported-reading states without introducing a vehicle fault.
4. Check disconnect, loss of dongle power, leaving the panel, app backgrounding and explicit reconnection. Confirm the panel clears readings and stops BLE polling, and that breakdown reporting remains available.

Physical connectivity, Bluetooth permissions on actual devices, clone interoperability and vehicle coverage remain unverified.
