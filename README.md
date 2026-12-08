# OnRaasta

On-demand roadside assistance platform connecting stranded drivers with nearby mechanics in Pakistan.

## Stack

| Layer      | Technology                                      |
|------------|-------------------------------------------------|
| Mobile     | Flutter, Riverpod, GoRouter, Google Maps        |
| Backend    | Node.js, Express, MongoDB, Socket.IO, Twilio    |
| AI Service | Python, FastAPI, Uvicorn                        |

## Location privacy and authenticated AI

Driver discovery returns only a count. Assigned-job tracking controls access to exact mechanic positions. Mobile text diagnosis and estimates use the authenticated Node API, with a separate internal key for the FastAPI hop. [Access policy and local/Northflank setup](docs/location-privacy-and-ai-boundary.md)

## Registration and job deadlines

Registration uses server-controlled, single-use verification challenges. Arrival uses a fresh assignment-scoped GPS fix, and configurable job and bid deadlines are enforced by the backend. [Verification and lifecycle configuration](docs/registration-and-job-lifecycle.md)

## Android push notifications

Place the Firebase Android configuration for `com.example.onraasta` at
`mobile/android/app/google-services.json` before building an FCM-enabled APK.
The file is Git-ignored. Android builds can still use the in-app inbox if
Gradle reports the file is missing, malformed, or for another package. Keep the existing
`ONRAASTA_SERVER_URL` and `ONRAASTA_AI_URL` Dart defines for the chosen environment.

### Configure the existing Northflank backend

1. In Northflank, open the OnRaasta project and its existing Node.js backend
   service. Open **Environment** and the **Runtime variables** editor.
2. Use the key-value editor to add `FCM_ENABLED` with the value `true`.
3. Add `FIREBASE_SERVICE_ACCOUNT_JSON` as a second runtime variable. For its
   value, paste the complete contents of the downloaded Admin SDK
   service-account JSON from the same Firebase project as the Android app.
   Paste the raw JSON object into the value field, with the existing JSON
   escapes inside its strings preserved. Use the downloaded credential locally
   and keep it out of the repository, logs, and build arguments.
4. Save the runtime variables. When ready to release, verify that the running
   backend revision includes the FCM code and uses the updated environment.
   The startup log reports `FCM delivery initialized` after local credential
   initialization. This message does not test delivery. Use an isolated Android
   account and installation for a later delivery check.

Set `FCM_ENABLED` to `false` to disable backend push. The inbox and Socket.IO
continue to work if push is disabled or misses an event. Android displays
generic system notifications in the background and opens the authorized
inbox item when tapped. Android notification settings, force-stop, and device
battery policies can affect delivery.

[Northflank runtime variables](https://northflank.com/docs/v1/application/secure/inject-secrets)
· [Firebase Admin credentials](https://firebase.google.com/docs/admin/setup)
· [Flutter FCM delivery and taps](https://firebase.google.com/docs/cloud-messaging/flutter/receive-messages)

## Trip tracking and navigation

Mechanics can open **Navigate to Driver** from an accepted or en-route
assignment. The destination is the saved breakdown pin. Android tries native
Google Maps and falls back to a Google Maps directions URL. Drivers see the
last confirmed mechanic fix, its freshness, straight-line distance, and the
ETA from the mechanic's offer.

On Android, tapping **Navigate to Driver** while en route starts continued
sharing when location and notification permissions allow it. Look for the
ongoing **OnRaasta location sharing** notification. Use **Foreground only**
in the active job to stop sharing outside the app. If the app or connection
stops, reopen OnRaasta to recheck the assignment and start navigation again.
Background operation depends on the Android device and battery settings.

Arrival remains a mechanic action. Set `JOB_ARRIVAL_RADIUS_METERS` to a
positive whole number to require the latest fresh, server-accepted mechanic
fix to be within that radius of the saved breakdown, allowing for the fix's
reported uncertainty. Leave it empty for the existing manual arrival policy.

[Google Maps URLs](https://developers.google.com/maps/documentation/urls/get-started)
· [Android location foreground services](https://developer.android.com/develop/background-work/services/fgs/service-types)

## SOS and temporary location sharing

Driver Home and Live Tracking open **Safety**. **Record SOS alert** stores an
OnRaasta alert, with a fresh GPS observation when available. The Admin
dashboard's **SOS Alerts** page shows records to signed-in administrators and
audits Admin resolutions. OnRaasta is not a monitored public emergency
dispatch service. An active or resolved record does not confirm that help
was requested from a public agency or that someone responded.

Drivers can save up to five private emergency contacts in their profile.
The Safety screen opens the device dialer, SMS composer, or share sheet.
The user chooses the recipient and confirms sending in the native app.
These actions use no automated SMS gateway or Twilio billing. The device,
carrier, and selected messaging app control delivery and any charges.
In Punjab, verified public numbers are Police **15** and Rescue **1122**.
[Punjab Police emergency helplines](https://punjabpolice.gov.pk/emergency_help)

A driver can consent to a temporary link for up to 30 minutes. Share it only
with trusted recipients. Use the HTTPS backend URL for share links outside
local development. The link opens a browser viewer and exposes only the most
recent available point and basic sharing status. The token is stored only as
a hash on the server. The link stops disclosing coordinates on expiry,
revocation, or server sign-out. It stops showing stale coordinates after
two minutes without a fresh observation.

Driver sharing uploads GPS only while OnRaasta is in the foreground.
Closing the app pauses updates. After a restart the driver can resume an
active session, or replace its link. Offline sign-out stops collection on
the device immediately. The server learns about sign-out when it receives
session revocation. Until then, stale-location and link expiry limits apply.

## Voice breakdown reporting

In **Report Breakdown**, open **Voice input**, allow the microphone, and
choose an available language. Tap **Start listening**, speak a short
description, then review the draft and tap **Add to description**. The app
appends the draft to the editable text. Accepted words follow the same
debounced diagnosis and manual **Find Mechanics** submission as typed words.

Voice input uses Android's on-device recognizer on supported Android 12+
devices. Available English and Urdu options depend on the speech service and
its language packs. Manual entry remains available, including Roman Urdu.
OnRaasta stores no raw audio. Only the accepted description text can reach
the existing AI diagnosis service. [Android speech recognition](https://developer.android.com/reference/android/speech/SpeechRecognizer)
## OBD-II diagnostics

Drivers can open **Profile → Settings → OBD-II diagnostics** to read vehicle data from a compatible BLE ELM327 adapter. Readings stay on the device. See the [OBD-II integration and verification guide](docs/obd-ii.md).

## Trained text diagnosis

The AI service includes local CPU-only inference for the trained multilingual
DistilBERT model. See the [AI service guide](ai-service/README.md) for artifact
extraction, local startup, readiness, measured results, and deployment prerequisites.
