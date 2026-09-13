# Awajahi — Android

Fleet operations for Indian transporters. Flutter, offline-first, against the
existing Node/Express/MongoDB backend at `api.awajahi.com`.

Current build: **0.9.10+14** · roughly 85% of the planned feature set.

## Running it

```bash
flutter pub get
flutter run                                  # production API
flutter run --dart-define=AWAJAHI_API=http://10.0.2.2:3001/api   # local backend
flutter run -t lib/main_preview.dart         # no login, seeded fixtures
```

`10.0.2.2` is the Android emulator's route to the host machine.

### The preview harness

`lib/main_preview.dart` renders the real screens against a seeded cache with
**the API pointed at a dead port on purpose**, so every fetch fails as a
genuine transport error rather than a mocked flag. That is what caught the
unhandled `DioException` in `ApiClient._send`, and it has found a defect in
every feature since. Use it.

Note its one blind spot: a build with no `INTERNET` permission looks identical
to the dead port. Test real connectivity against a real server.

## Building a release

```bash
flutter build apk --release --split-per-abi
```

Signing comes from `android/key.properties` and `android/upload-keystore.jks`.
Both are gitignored and exist on one machine only. **If that keystore is lost
the app can never be updated on the Play Store under the same listing.** Back
it up.

Release APKs are attached to the GitHub release for each tag, not committed.

## Layout

```
lib/
  core/          the parts every feature leans on
    db/          Drift cache + outbox tables
    error/       ApiError — one type for five server envelope shapes
    money/       Money — integer paise, the only money type
    net/         ApiClient, cookie jar, multipart, authenticated download
    outbox/      queued writes with idempotency keys, serial drain
    crash/       reports to our own backend; Sentry will not build here
    theme/       design tokens, dark-first
    time/        IST helpers; never toIso8601String() for a date field
  features/
    auth/        login, OTP, forced password change, tenant switcher
    home/        the command centre
    trips/       list, detail, the six-rung timeline, create
    money/       overview, transactions, every report
    capture/     the + sheet — expenses and payments, all queued
    challan/     pending fines across the fleet
    compliance/  six expiry dates per lorry, plus reminders
    documents/   the library, browsed as folders
    contacts/    customers, suppliers, drivers, lorries
    fleet/       one truck payload, decoded three ways
    team/        who has access to this company, and as what
    shell/       the tab bar and the More tab
```

## Things that will bite you

Learned the hard way; each is commented at the site.

- **Auth is cookie-only.** No token appears in any response body. `refresh`,
  `logout` and `switchTenant` all read the refresh cookie directly.
- **Five different error envelope shapes.** Decoded by inspecting the value,
  never by trusting the key name.
- **Money is mixed.** Decimal128 serialises to a `String` for Invoice fields
  and `Expense.amount`; a plain number for `Trip.amount` and
  `PartyPayment.amount`. Dashboard figures are in **rupees**, not paise.
  `Money.from` handles all of it — never `double.parse` at a call site.
- **`money_in` on the server double-counts freight** already paid for. The app
  reads `cash_in`. The app and the web dashboard will disagree; the app is
  right.
- **`documents_expiring_30d` is not a document count.** It counts lorries over
  three of six expiry fields, and `trucks_expiring_30d` counts the other
  three, so they cannot be added. Compliance data is read locally instead.
- **`pending_payable` is wrong** — it sums payments already made, so it grows
  as you pay a supplier down. Not shown anywhere.
- **Outfit and Inter are variable fonts** whose default instance is Thin(100).
  `TextStyle` must set `fontVariations` as well as `fontWeight`.
- **`CrossAxisAlignment.stretch` inside a ListView** resolves to infinite
  height. Debug throws; release silently aborts the sliver's layout pass and
  every widget below it vanishes.
- **A `Container` with `alignment:` inside a `Wrap`** expands to the full row,
  because Wrap hands children a bounded maxWidth. Use a min-sized `Row`.
- **The app version is written twice** — `pubspec.yaml` and the
  `CrashReporter.appVersion` line in `main.dart`. Bump both, or every crash
  report from the field points at the wrong build.
- **`flutter_image_compress` applies the Kotlin Gradle Plugin**, which future
  Flutter versions will refuse to build. Not broken today. It is what keeps
  uploads under the server's 5 MB cap, so it cannot simply be dropped.

## Tests

```bash
flutter test
```

467 tests. Decode tests pin the wire contract; widget tests pin rendered
geometry for the two layout traps above, which no decode test would catch.

`shell_tabs_test.dart` pins something subtler: the tab bar calls
`goBranch(i)` with the index into `kTabs`, so that list has to match the
branch order in `core/router.dart`, and nothing in the type system says so.

## Backend

Separate repo. Mobile-driven changes so far: pagination made opt-in (BE-03),
a transactional challan-to-expense endpoint (BE-04), four live security fixes,
and `cash_in` on money-overview.
