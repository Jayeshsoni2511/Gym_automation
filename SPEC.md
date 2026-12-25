# SPEC.md — Gym Manager App (v1)

## 1. Purpose and scope
Build an offline-first Android gym management app using Flutter and local SQLite (Drift), distributed as a signed APK. The gym owner can manage members, memberships, renewals, payments, plans, notifications, and backups without an account or internet connection for core features. Sharing a backup or APK is optional.

**Locked v1 scope:** no login, cloud sync, attendance, WhatsApp reminders, pending dues, partial payments, PIN lock, multilingual support, or PDF reports. Optional sharing of backup files through WhatsApp, Gmail, or Drive is allowed; it is not automated messaging. Put future ideas in `LATER.md`.

## 2. Architecture and dependencies
- `lib/data/`: Drift tables, database, migrations, repository.
- `lib/domain/`: pure Dart models, status, renewal, validation and search rules; no Flutter imports.
- `lib/ui/`: Material 3 screens, widgets and Riverpod providers.
- `lib/notifications/`: local notification scheduling and tap handling.
- `lib/backup/`: database backup, restore, export and CSV import.
- `test/`: unit, repository and other tests.
- Root: `SPEC.md`, `LATER.md`, `pubspec.yaml`.

Packages: `flutter_riverpod`, `drift`, `drift_flutter`, `path_provider`, `intl`, `flutter_local_notifications`, `timezone`, `flutter_timezone`, `share_plus`, `file_picker`, `csv`, `url_launcher`; dev dependencies `drift_dev`, `build_runner`. Use `flutter pub add` for current compatible versions. Launcher icon tooling is added during packaging.

## 3. Data layer (schema version 1)
Dates are TEXT `yyyy-MM-dd` unless otherwise specified; money is INTEGER rupees. Preserve foreign keys and transactions.

| Table | Columns |
|---|---|
| `plans` | `id`, `name`, `duration_months`, `price`, `is_active` |
| `members` | `id`, `name`, `phone`, `join_date`, `notes`, `is_archived`, `created_at` |
| `memberships` | `id`, `member_id` (foreign key), `plan_name` (snapshot), `amount_paid`, `payment_mode` (`cash`, `upi`, `card`, `other`), `start_date`, `end_date` (inclusive), `created_at` |
| `settings` | `key`, `value` |

Indexes: `memberships(end_date)`, `memberships(member_id)`, `members(phone)`.

Default settings: `expiry_window_days = 3`, `notify_time = 09:00`, and `last_backup_at` (unset until backup). Copy plan names into memberships so later edits do not change history. Current membership is the membership with the latest `end_date`. Never persist a status column; derive status from dates. Never use floating-point money. `created_at` is used for payment collection summaries; its precise storage representation is not specified in the source.

Repository contract:
- `addMemberWithMembership(...)` — one transaction.
- `renew(memberId, plan, start, end, amount, mode)`.
- `undoLastMembership(memberId)`.
- `watchMembers(query, filter)` — live stream of member and current end date.
- `watchCounts(today, windowDays)`.
- `membershipHistory(memberId)`.
- `updateMember`, `archiveMember`, plan CRUD, settings get/set, `exportRows()`.

No repository/domain function should call `DateTime.now()`; pass `today` explicitly. Use in-memory SQLite for tests. Debug-only seeder: 300 members, expiry dates from 30 days ago to 60 days ahead, including today. Every schema change requires a version bump, migration, and upgrade test with an old database file.

## 4. Domain rules

### Membership status
`end_date` is the last valid day. Compare date-only values:
- `endDate < today`: **Expired**.
- Otherwise, `endDate - today <= windowDays`: **Expiring** (includes today).
- Otherwise: **Active**.

### Renewal
Confirm this default with the gym owner:
- If the current membership has not expired, new start = old `end_date` + 1 day.
- If it has expired, new start = today.
- New end = `addMonthsClamped(start, durationMonths)` − 1 day.
- Clamp month-end dates to the last valid day of the target month before subtracting one day.

Required examples:
| Start | Months | End |
|---|---:|---|
| 2026-12-05 | 1 | 2027-01-04 |
| 2026-12-05 | 3 | 2027-03-04 |
| 2026-12-05 | 12 | 2027-12-04 |
| 2026-01-31 | 1 | 2026-02-27 |
| 2028-01-31 | 1 | 2028-02-28 |

Test expiry today, expiry yesterday, renewal on expiry day, and renewal after expiry. Read the date logic line by line before release.

### Search, dashboard and validation
- Case-insensitive name match; partial phone match.
- Sort Expiring by earliest `end_date`.
- Expired list defaults to last 30 days, with 90 days and All filters.
- Phone: 10 digits, optionally prefixed by `+91`. Duplicate phone warns but does not block normal entry.
- Refresh today's date on app resume and at midnight.
- Dashboard: Active, Expiring, Expired, New/Renewed in last 7 days, collection today and this month.
- New badge: exactly one membership; Renewed otherwise. Collections sum `amount_paid` by `created_at`.

## 5. UI requirements
Use Material 3, large tap targets, simple language and one-handed operation. Status must use both color and text: green Active, amber Expiring, red Expired. Lists use `ListView.builder` and helpful empty states. Bottom navigation: Home, Members, Settings. Floating + adds a member.

- **Plans:** Settings → Plans; add, edit, archive; default durations 1, 3, 6, 12 months.
- **Add member:** required name, validated phone, plan dropdown, start date (default today), amount prefilled from plan, Cash/UPI/Card, notes. Save member and first membership atomically.
- **Members:** All, New, Expiring, Expired tabs; search; row shows name, phone and relative expiry; tap for details.
- **Details:** name, phone, Call button, status and days, membership history; edit and archive with confirmation.
- **Renew:** bottom sheet with plan, live computed dates, amount, payment mode, Confirm; show Undo snackbar for 10 seconds.
- **Home:** tappable Expiring, Expired, New/Renewed this week and Active cards, plus collections today/month.
- **Settings:** expiry window, notification time, plans, backup, About with app version and developer contact.
- Validate forms, show loading states, use numeric phone keyboard and check small-screen text.

## 6. Notifications
Daily local summary, default 09:00. Schedule the next 14 days using `NotificationScheduler.rescheduleAll()`: cancel existing schedules, calculate expiring-window and expired-in-last-30-days counts for each day, skip zero/zero days. Use inexact scheduling (`AndroidScheduleMode.inexactAllowWhileIdle`). Recalculate at app start, resume, and after add, renew, edit, archive or settings changes. Ask Android 13+ notification permission after the first member is saved. Configure boot receivers and route notification taps to Expiring. If the app is not opened for 14 days, notifications may stop. Force-stop cancels alarms until reopening; configure unrestricted battery and autostart on affected phones. Test delivery with app closed and after reboot on a real device.

## 7. Backup, restore and CSV
- Backup with SQLite `VACUUM INTO` a temporary consistent copy named `gym_backup_yyyy-MM-dd.db`; share using `share_plus`. Save `last_backup_at`; show a Home backup banner when older than 7 days.
- Restore with `file_picker`; validate SQLite, expected tables and schema version; confirm, close database, replace file and restart. Do not rely on Android Auto Backup.
- Export members with current plan, start, end, status and amount, plus membership history; CSV/Excel-compatible export.
- Import template columns: `name, phone, plan, start_date, end_date, amount_paid`. Accept `dd/MM/yyyy` and `yyyy-MM-dd`; handle UTF-8 BOM. Preview valid rows in green and invalid rows in red with reasons (invalid phone/date or end before start). Skip duplicate phones during import. Import all valid rows in one transaction and show imported/skipped summary. Test 300 rows with 10 invalid → 290 imported, 10 reported.

## 8. Android release and data safety
Keep the Android application ID unchanged after deployment. Use a private repository. Never commit `.jks` files, `key.properties`, passwords or backup databases. Keep the release signing key and credentials backed up separately and securely. Losing the signing key prevents normal updates to installed copies. Increment the build number after `+` in `pubspec.yaml` for each release. Build with `flutter build apk --release`; test the release APK on a real phone, including notifications, backup and import. Verify upgrade installation preserves existing data.

## 9. Implementation order and acceptance
| Stage | Deliverable |
|---|---|
| Day 0 | Setup, project structure, dependencies, default app runs on real phone |
| Days 1–2 | Data layer, repository tests and debug seeder |
| Day 3 | Pure Dart domain rules and date tests |
| Days 4–7 | Plans, members, renewals, dashboard and settings |
| Day 8 | Local notifications tested on device |
| Days 9–10 | Backup, restore, export and CSV import |
| Day 11 | Signed APK and upgrade test |
| Day 12 | Pilot at real gym and handover |

For data and domain, write tests first. Work on one layer at a time; preserve earlier interfaces unless a change is explicitly approved. After each session run `flutter analyze`, `flutter test`, test on a real phone, and commit. Do not invent requirements or modify unrelated layers. Ask before destructive database or architecture changes. Follow this specification when generating code.

## 10. Decisions still requiring confirmation
- Confirm renewal rule with the gym owner.
- Source does not define default plan names/prices, exact database timestamp representation, tie-breaking when end dates match, or detailed behavior for members without a membership. Do not invent these silently.
- No payment gateway: record manual Cash/UPI/Card payments only.

## Appendix: Original build guide
The following retains the supplied guide for detailed instructions, acceptance tests and pilot checklist. Some formatting from the extracted document has been normalized.


---

Gym Manager App — Layer-by-Layer Build 
Guide
Offline Android app (Flutter + SQLite) shared as an APK. Build bottom-up, one layer per
session, so each layer is tested before the next one sits on top of it. A 'day' below means
one focused 3–4 hour session.
Day plan
Day 0 — Setup
Days 1–2 — Layer 1: Data
Day 3 — Layer 2: Logic
Days 4–7 — Layer 3: UI
Day 8 — Layer 4: Notifications
Days 9–10 — Layer 5: Backup, export, CSV import
Day 11 — Layer 6: APK packaging
Day 12 — Pilot at a real gym, fix what breaks
Rules for building with AI-generated code
1. Keep a SPEC.md in the repo root with the schema, status rules and renewal rule from
this guide. Paste it at the start of every AI session.
2. One layer per session. For Layers 1 and 2, ask for the tests first, then the code.
3. After every session: run 
flutter analyze and 
flutter test , run the app on a real
phone, then 
git commit .
4. When starting a new layer, paste in the existing interfaces from earlier layers and tell
the AI not to change them.
5. Read the Layer 2 date logic line by line yourself. A wrong expiry date costs the owner
money and costs you the customer. Skim the rest, but always run it.
6. v1 scope is locked: no login, no cloud, no attendance, no WhatsApp. New ideas go in
LATER.md.
Day 0 — Setup
Goal: a blank app running on your own phone.
1. Install the Flutter SDK and Android Studio (it provides the Android SDK). Run 
doctor until the Android toolchain is green.
flutter
2. On a real Android phone: enable Developer options and USB debugging. 
flutter
devices should list it.
3. Create the project: 
flutter create gym_manager --org com.yourname --
platforms=android . Your package ID becomes com.yourname.gym_manager. Never
change it after the app is installed on an owner's phone, or updates will stop working.
4. 
git init , create a private GitHub repo, and add 
.gitignore now.
5. Create this folder structure:
lib/
data/           
*.jks and 
key.properties to
drift tables, database, repositories
domain/         
imports)
ui/             
notifications/
backup/
test/
SPEC.md
LATER.md
models, status rules, renewal rules (pure Dart, no Flutter 
screens, widgets, providers
6. Add packages with 
flutter pub add so you get current versions: flutter_riverpod,
drift, drift_flutter, path_provider, intl, flutter_local_notifications, timezone,
flutter_timezone, share_plus, file_picker, csv, url_launcher. Dev packages: drift_dev,
build_runner.
Done when: 
flutter run shows the default Flutter app on your phone.
Layer 1 — Data (Days 1–2)
Goal: a database on the phone that cannot lose or corrupt data and answers every
question the UI will ask.
Tables (dates are TEXT in yyyy-MM-dd form, money is INTEGER rupees):
plans: id, name, duration_months, price, is_active
members: id, name, phone, join_date, notes, is_archived, created_at
memberships: id, member_id (foreign key), plan_name (copied at purchase time),
amount_paid, payment_mode (cash / upi / card / other), start_date, end_date (last
valid day, inclusive), created_at
settings: key, value (expiry_window_days = 3, notify_time = 09:00, last_backup_at)
Indexes: memberships(end_date), memberships(member_id), members(phone).
Design decisions to keep:
Text dates avoid timezone bugs and sort correctly in SQL.
The plan name is copied into memberships, so editing a plan later never rewrites
history.
A member's current membership is their row with the latest end_date.
Never store a status column. Status is derived from end_date (Layer 2), so no nightly
job is needed to flip flags.
Integer rupees, never floats.
Repository methods the UI will call:
addMemberWithMembership(...) in ONE transaction
renew(memberId, plan, start, end, amount, mode)
undoLastMembership(memberId)
watchMembers(query, filter) returns a live stream of member + current end_date
watchCounts(today, windowDays) for the dashboard
membershipHistory(memberId)
updateMember, archiveMember, plan CRUD, settings get/set
exportRows() for Layer 5
Migrations: start at schemaVersion = 1. Every later schema change means: bump the
version, write the upgrade step, and test upgrading a real old database file. Once the first
gym has real data, a careless change wipes it.
Seeder: a debug-only function that inserts 300 members with end dates from 30 days ago
to 60 days ahead, including some expiring today.
Prompt for the AI:
Using Flutter + drift (SQLite), implement ONLY the data layer from SPEC.md:
the 4 tables, indexes, and a repository with the listed methods.
Dates are TEXT yyyy-MM-dd, money is int rupees. No function may call
DateTime.now(); pass today in as a parameter. Write tests first, using an
in-memory database. Add a debug-only seeder for 300 members. No UI.
Done when: tests pass for add, renew twice, current-membership lookup, and the
expiring and expired filters; the seeder fills the database.
Pitfall: the AI will sneak in DateTime.now() inside queries. Reject that, because it makes
your tests meaningless.
Layer 2 — Logic (Day 3)
Goal: every rule of the business in pure Dart that you can unit test without a phone.
Status rule (end_date is the last valid day, so a member expiring today is still valid today):
statusFor(endDate, today, windowDays)
endDate < today               -> expired
endDate - today <= windowDays -> expiring   (0 days left = expires today)
otherwise                     -> active
Compare date-only values, never timestamps.
Renewal rule (confirm with the gym owner; this is the default):
If the current membership has not expired: new start = old end_date + 1 day, so no
paid days are lost.
If it has expired: new start = today.
New end = addMonthsClamped(start, durationMonths) minus 1 day.
Test cases the AI must pass:
start 2026-12-05, 1 month → ends 2027-01-04
start 2026-12-05, 3 months → ends 2027-03-04
start 2026-12-05, 12 months → ends 2027-12-04
start 2026-01-31, 1 month → ends 2026-02-27 (Jan 31 + 1 month clamps to Feb 28, minus
1 day)
start 2028-01-31, 1 month → ends 2028-02-28 (leap year: Feb 29 minus 1 day)
Month-end starts give odd-looking results under any rule. Decide once, write it in
SPEC.md, and test it.
Dashboard numbers:
Active, expiring (within the window), expired
New or renewed in the last 7 days (badge 'New' if the member has exactly one
membership, 'Renewed' otherwise)
Collected today and collected this month (sum of amount_paid by created_at)
The Expired list defaults to the last 30 days, with chips for 90 days and All, so it does
not grow forever.
Other logic:
Search: case-insensitive name match plus partial phone match.
Sort Expiring by end_date ascending (soonest first).
A todayProvider that refreshes on app resume and at midnight, so an app left open
overnight does not show yesterday's statuses.
Phone validation: 10 digits, with optional +91 prefix. A duplicate phone shows a
warning, not a hard block.
Prompt for the AI:
Implement the domain layer in lib/domain as pure Dart (no Flutter imports):
statusFor, computeRenewalPeriod, addMonthsClamped, phone validation,
search matching. Rules and test cases are in SPEC.md. Write the unit tests
first, covering every test case listed, plus: expires today, expired
yesterday, renew on expiry day, renew after expiry.
Done when: all tests pass and you can explain each date line to someone else.
Layer 3 — UI (Days 4–7)
Goal: an owner with no technical skill can add, find and renew a member in under 20
seconds, one-handed.
Design rules:
Material 3, big tap targets, no jargon.
Status is color plus a text label: green Active, amber Expiring, red Expired. Never color
alone.
List rows show name, phone, and 'Expires in 2 days' or 'Expired 5 days ago'.
Use ListView.builder for lists. Show a helpful empty state on every list.
Navigation: bottom bar with Home, Members, Settings. A floating + button adds a
member.
Day 4 — Plans and Add Member
Settings → Plans: add, edit, archive plans (name, months, price). Seed defaults: 1, 3, 6,
12 months.
Add Member form: name (required), phone (validated), plan dropdown, start date
(default today), amount paid (prefilled from the plan price), payment mode chips
(Cash / UPI / Card), notes. Save creates the member and the first membership in one
transaction.
Day 5 — Members list
Tabs: All | New | Expiring | Expired, plus a search box at the top.
Tapping a row opens member detail.
Day 6 — Member detail and Renew
Detail screen: name, phone, a Call button (opens the dialer), status chip with days left,
and the membership history list.
A big Renew button opens a bottom sheet: choose plan, see the computed new start
and end dates update live, amount, payment mode, Confirm.
After renewing, show a snackbar with Undo for 10 seconds, because renewals are
money.
Edit and archive member, with a confirm dialog before archiving.
Day 7 — Dashboard, Settings, polish
Home: four tappable cards (Expiring, Expired, New/Renewed this week, Active), each
opening the matching filtered list, plus collected today / this month.
Settings: expiry window days (default 3), notification time (used in Layer 4), plans,
backup (Layer 5), About screen with app version and your contact number.
Polish: form validation messages, loading states, keyboard types (phone → numeric),
text size sanity on a small phone.
Prompt template (swap in the day's screens):
Build these screens in lib/ui using Riverpod and the existing repository
and domain layers: [paste the day's list]. Do not modify lib/data or
lib/domain. Material 3, large tap targets, status shown as color + text.
Use the SPEC.md rules for status and renewal.
Done when: you can add 10 members, renew two, and every list and count on Home
matches what you expect.
Layer 4 — Notifications (Day 8)
Goal: a daily 9 AM alert on the owner's phone, for example: '3 memberships expiring soon,
2 expired recently.'
How it works: counts for future days are predictable from stored dates, so schedule the
next 14 days of notifications ahead of time. A NotificationScheduler.rescheduleAll()
function cancels everything, then for each of the next 14 days at the notify time computes
the counts and schedules one notification. Skip days where both counts are zero.
Call rescheduleAll(): at app start, on app resume, and after any add, renew, edit, archive,
or settings change.
Decisions that save you pain:
Use inexact scheduling (AndroidScheduleMode.inexactAllowWhileIdle). Exact alarms
need a special permission that Android denies by default on newer versions, and a few
minutes of drift on a morning summary is fine.
Ask for notification permission (Android 13+) right after the first member is saved, not
at cold start, when the request makes sense to the owner.
Add the plugin's boot receivers to AndroidManifest.xml so schedules survive a phone
reboot (follow the flutter_local_notifications setup docs).
Tapping a notification opens the Expiring tab (use the payload).
If the owner never opens the app for 14 days, notifications stop. That is acceptable for
v1.
Test it for real:
Temporarily schedule one for 1 minute ahead and confirm it fires with the app closed.
Reboot the phone and confirm the next one is still scheduled.
Force-stopping an app on Android cancels its alarms until it is opened again. That is
normal.
On Xiaomi, Oppo, Vivo and similar phones, battery optimizers kill alerts. At handover,
set the app to Unrestricted battery and enable Autostart.
Prompt for the AI:
Implement lib/notifications: NotificationScheduler.rescheduleAll() using
flutter_local_notifications with inexact scheduling. For each of the next
14 days at notify_time, compute (a) members who will be in the expiring
window that day and (b) members expired in the last 30 days, using the
existing repository. Skip days with zero for both. Add the Android 13
permission request, the boot receivers in the manifest, and a tap handler
that opens the Expiring tab. Call rescheduleAll after every data change.
Done when: all four tests above pass on your real phone.
Layer 5 — Backup, export and CSV import (Days 9–10)
Goal: a lost phone must not mean a lost register, and moving the paper register in must be
painless.
Day 9 — Backup and restore
Backup: create a consistent copy of the SQLite file (use 
VACUUM INTO a temp file
rather than copying a live database), name it gym_backup_yyyy-MM-dd.db, and open
the share sheet via share_plus so the owner can send it to WhatsApp, Gmail or Drive.
Restore: file_picker to choose the file, validate it (opens as SQLite, has the expected
tables, schema version not newer than the app), ask for confirmation, close the
database, replace the file, and restart the app.
Save last_backup_at. If it is older than 7 days, show a banner on Home: 'Back up now'.
Do not rely on Android Auto Backup for a sideloaded APK.
Excel/CSV export: members with their current plan, start, end, status and amount,
plus a membership history file.
Day 10 — CSV import
Provide a downloadable template with columns: name, phone, plan, start_date,
end_date, amount_paid.
Accept dd/MM/yyyy and yyyy-MM-dd dates and handle a UTF-8 BOM, since Excel
adds one.
Show a preview screen: valid rows in green, bad rows (invalid phone, bad date, end
before start) in red with the reason.
Skip duplicates by phone, import all valid rows in one transaction, and finish with a
summary like '142 imported, 3 skipped'.
Workflow for the first gym: you or their staff type the paper register into the template
sheet, then import it. Allow a day for this at each new gym.
Prompt for the AI:
Implement lib/backup: (1) backup via VACUUM INTO to a dated .db file and
share_plus; (2) restore with validation and confirmation; (3) CSV/Excel
export; (4) CSV import with template download, preview with per-row
errors, phone dedupe, single transaction, summary. Add the 7-day backup
banner. Reuse existing repository methods; do not change the schema.
Done when: you back up, wipe the app's data, restore, and every count matches. A 300
row CSV with 10 deliberately bad rows imports 290 and reports 10.
Layer 6 — Packaging and handover (Day 11)
Goal: a signed release APK that installs over older versions without losing data.
1. Set the app name and a launcher icon (flutter_launcher_icons).
2. Create the signing key once: 
keytool -genkey -v -keystore gym-release.jks 
keyalg RSA -keysize 2048 -validity 10000 -alias gym . Configure it through
android/key.properties as in Flutter's release-signing docs. Back up the .jks and its
passwords in two separate places. If you lose it, installed apps can never be updated.
3. Set the version in pubspec.yaml, e.g. 
version: 1.0.0+1 . The number after + must
increase with every release.
4. Build: 
flutter build apk --release . The file is build/app/outputs/flutter-apk/app
release.apk.
5. Test the RELEASE build on a real phone, not just debug. Check notifications, backup
sharing, and CSV import there.
6. Upgrade test: install v1.0.0+1, add data, bump to 1.0.1+2, build, install over the top, and
confirm the data is still there.
7. Share the APK through Drive or WhatsApp. On the owner's phone, allow 'install
unknown apps' for the app that opened the file. If Play Protect warns about an
unrecognized app, tap More details → Install anyway.
Day 12 — Pilot and handover checklist
Import their real register through the CSV template.
Create their plans and confirm the renewal rule with them.
Set the notification time and fix the battery settings on their phone.
Show them backup and restore, and do one backup together.
Leave your number in the About screen.
Watch them use it for 10 minutes without helping. Everything they hesitate on is a
bug.
Offer the first gym a free or discounted pilot in exchange for honest feedback, then
set your price.
Later (not in v1)
Cloud backup and multi-device sync (the natural recurring-fee feature)
WhatsApp reminders through the official Cloud API
Pending dues and partial payments
Attendance with QR check-in
PIN lock to protect member data
Hindi and Kannada language support
Daily and monthly collection reports as PDF
