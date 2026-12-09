# OnRaasta UI modernization

## Visual system

Flutter uses one Material 3 theme builder for the existing light and dark preferences. The principal surfaces are midnight `#0B1220`, panel navy `#121E32`, and light canvas `#F8FAFC`. Primary actions use `#2563EB`, interactive text on navy uses `#98B9FF`, and the orange OnRaasta accent remains recognizable. Success, warning and emergency colours are paired with text or icons. Emergency actions use `#DC2626` with a white label. The Admin workspace uses the same dark canvas, surfaces and action colours through Tailwind tokens.

Mobile headings use a 32/26/22 px scale and platform typography on the updated surfaces. The platform can supply fallback fonts for Urdu in text fields. Legacy feature branding retains the existing font references. Admin retains Syne headings and DM Sans body text with a system fallback. Mobile spacing uses 16 px gutters, 24 px section spacing, 14 px component corners and 48 px primary controls. Wider dashboard and form layouts constrain their reading width. Typography, cards and feedback use the installed system fonts and existing icon assets.

Shared mobile components include `SectionHeading`, `IconTile`, `ScreenNotice`, and the existing card, form, button, assignment, status badge and tab scaffold rebuilt around common styles. The tab scaffold retains each tab and retraces the existing system Back history. The SOS button replaces continuous pulsing with a labelled, steady red action that opens the existing Safety workflow. Shared loading skeletons respect reduced-motion preferences.

## Driver and Mechanic

- **Entry screens.** Splash keeps the original session recovery and configuration handling in a scrollable presentation. Login adds a bounded form, clear input labels, phone autofill hints, a labelled password reveal action and keyboard dismiss on scroll. Onboarding has quieter selection surfaces. OTP positions resize on small screens and keep the existing verification and resend rules.
- **Driver dashboard.** A prominent assistance action, authenticated welcome when a name is available, existing assignment and notification states, quick services and a dedicated OBD-II shortcut. The nearby map lives in a scrollable card. It can still refresh and recenter without publishing an invented location. Emergency help remains visible with the existing SOS safeguards.
- **Reporting and diagnosis.** Location selection, coordinates, voice, optional job attachments and diagnosis are in one scrollable form. Model output shows the actual model score, indicative PKR range and required skill. Inference, uncertainty and service failure have distinct states. Confirming suggestions and choosing a manual fault use the existing controls. Image analysis is offered on the verified local path, and protected ordinary photo attachments remain available when analysis is unavailable.
- **Offers and tracking.** Accessible choice chips preserve the existing sort options. Offer values and labels wrap at narrow widths. Tracking retains distinct Driver and Mechanic map markers and uses the authoritative status, location freshness and quoted ETA. The assigned mechanic card, contact actions and progress can scroll separately from the map viewport. Job costs and location access remain governed by the existing records and permissions.
- **Mechanic dashboard.** A labelled availability switch preserves the profile-approval gate, and the scrollable dashboard shows assignment recovery, incoming requests and GPS availability. Removed the hard-coded city and online map label. Job details prioritize navigation, preserve status and pricing, and wrap earnings values on narrow screens. The financial views continue to distinguish booked calculations from payment.
- **Diagnostics and supporting screens.** OBD-II uses a connection panel and responsive live reading cards. Unavailable readings remain explicit, and test simulation stays labelled. Shared styling also reaches account settings, history, documents, notifications, chat, reviews, emergency sharing, photo receipts, and disputes. Photo files and dispute failures use a common accessible notice without changing their access rules. No raw vehicle telemetry is sent off-device.

## Admin workspace

The dashboard has a responsive navigation drawer, current-page links, a keyboard skip link, visible focus, sign-out and a bounded content area. The sign-in form has a focused layout and labelled controls. Dashboard metrics use consistent icon tiles and tabular numbers, with an accessible loading state, SOS refresh and existing financial disclosures. A shared panel, table and status language extends to analytics, account and document controls, jobs and protected files, SOS, and disputes. Wide tables may scroll within their containing panel. Existing authorized actions and confirmation steps were retained.

## Verification scope

Browser captures use a loopback Next.js source snapshot and intercepted local fixtures. Fixture account and dashboard values are synthetic testing data. Flutter visual captures use the actual widgets with a neutral stand-in for native map tiles and Windows font fallback. Some screens retain legacy custom layout or typography. No physical Android keyboard, location permission, map tile, live route, BLE, or production admin session was tested. There is no authoritative single active-vehicle selection on Driver Home, and there is no existing Admin review-moderation workflow to restyle. Reviews and their aggregates retain existing functionality.

Model files, training, inference thresholds, OBD-II transport and backend authorization are outside the presentation changes. The SDS and its audit statuses were left as recorded because visual changes alone provide no new production or compliance evidence.

### Representative captures

| Screen | Before | After |
| --- | --- | --- |
| Driver login | Baseline runner found a horizontal overflow and failed remote font loading | [Login](../.task-temp/ui-modernization/login-after.png) |
| Driver dashboard | | [Driver dashboard](../.task-temp/ui-modernization/driver-home-after.png) |
| Breakdown and AI | | [Location and reporting](../.task-temp/ui-modernization/report-after.png), [fixture diagnosis](../.task-temp/ui-modernization/diagnosis-after.png) |
| Recommended offers | | [Fixture offer](../.task-temp/ui-modernization/offers-after.png) |
| Live tracking | | [Tracking](../.task-temp/ui-modernization/tracking-after.png) |
| Mechanic dashboard and assignment | | [Dashboard](../.task-temp/ui-modernization/mechanic-home-after.png), [Active job](../.task-temp/ui-modernization/mechanic-job-after.png) |
| OBD-II | [Disconnected baseline](../.task-temp/ui-modernization/obd-before.png) | [Disconnected panel](../.task-temp/ui-modernization/obd-after.png) |
| Admin sign-in | [Baseline](../.task-temp/ui-modernization/admin/ui-smoke.cy.js/admin-login-before-fit.png) | [Updated](../.task-temp/ui-modernization/admin/ui-smoke.cy.js/admin-login-after-fit.png) |
| Admin overview | [Baseline](../.task-temp/ui-modernization/admin/ui-smoke.cy.js/admin-overview-before-fit.png) | [Updated](../.task-temp/ui-modernization/admin/ui-smoke.cy.js/admin-overview-after-fit.png) |

The browser runs rendered the Admin at 1260 × 700, confirmed there was no page-wide horizontal overflow at 768 × 1024 and verified opening and closing the new tablet navigation. Mobile captures used a 390 × 844 widget viewport. The persistent narrow-screen tests use 320 × 600 and 1.6× text scaling.

### Local checks

Run the Flutter checks from `mobile`. The last input below is a local capture harness in the ignored `.dart_tool` directory. Omit that input and the capture define to run the persistent tests on another checkout.

```powershell
flutter test --no-pub --concurrency=2 test/ui_modernization_test.dart test/breakdown_handoff_test.dart test/bidding_navigation_test.dart test/tracking_map_test.dart test/obd_test.dart test/system_back_navigation_test.dart test/assignment_navigation_test.dart test/job_files_test.dart test/job_dispute_test.dart test/safety_test.dart test/profile_test.dart test/registration_rules_test.dart .dart_tool/ui_capture_test.dart --dart-define=UI_CAPTURE=after --reporter expanded
```

All 117 checks passed, including the mobile capture harness. The Windows runner used the local Flutter SDK's Dart executable and Flutter tool snapshot. It redirected temporary build files to the workspace after the system drive ran out of space. The profile test assertion now checks the existing instructions for manually contacting a saved emergency contact.

The final progress and skill chip layouts were also checked with `flutter test --no-pub --no-test-assets test/profile_test.dart test/assignment_navigation_test.dart .dart_tool/ui_capture_test.dart --dart-define=UI_CAPTURE=after --reporter expanded`. All 40 checks passed, including the latest capture run.

Targeted `dart analyze` of the edited Flutter paths reported no errors or warnings and ten informational lints. The final pass for `active_job_screen.dart`, `skill_chip.dart` and `profile_test.dart` reported no issues. The Admin TypeScript check `node node_modules/typescript/bin/tsc --noEmit --incremental false` passed. Cypress ran `cypress run --browser electron` with the local `ui-smoke.cy.js` fixture project against `127.0.0.1:3081` (baseline) and `127.0.0.1:3082` (updated). Each passed one browser test. The bundled Electron runner emitted its deprecation notice. `git diff --check` passed.

### Changed files

| Area | Paths |
| --- | --- |
| Flutter theme | `mobile/lib/core/theme/{app_colors,dark_theme,light_theme,onraasta_theme}.dart` |
| Shared Flutter widgets | `mobile/lib/core/widgets/{assignment_panel,home_tab_scaffold,loading_shimmer,onraasta_button,onraasta_card,onraasta_input,screen_section,skill_chip,sos_button,status_badge}.dart` |
| Entry screens | `mobile/lib/features/auth/{login_screen,otp_screen,role_selection_screen,splash_screen}.dart` |
| Driver views | `mobile/lib/features/user/{job_in_progress_screen,live_tracking_screen,mechanics_found_screen,obd_panel_screen,report_breakdown_screen,safety_screen,user_home_screen,user_profile_screen}.dart` |
| Mechanic views | `mobile/lib/features/mechanic/{active_job_screen,mechanic_earnings_screen,mechanic_home_screen}.dart` |
| Shared feature views | `mobile/lib/features/shared/{job_dispute_screen,job_files_screen,notifications_screen}.dart` |
| Flutter shell, presentation gate and tests | `mobile/lib/main.dart`, `mobile/lib/services/ai_service.dart`, `mobile/test/{ui_modernization_test,profile_test}.dart` |
| Admin shell and common components | `admin/tailwind.config.ts`, `admin/app/{globals.css,layout.tsx}`, `admin/app/components/{account-management,admin-status,document-review}.tsx` |
| Admin pages | `admin/app/page.tsx`, `admin/app/{analytics,disputes,jobs,jobs/[id],login,sos}/page.tsx` |
