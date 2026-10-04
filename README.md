# Awajahi — Android

Fleet operations for Indian transporters. Flutter, offline-first, against the
existing Node/Express/MongoDB backend at `api.awajahi.com`.

Current build: **0.9.16+20** · roughly 94% of the planned feature set.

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
    compliance/  six expiry dates per lorry, reminders, public share links
    documents/   the library, browsed as folders
    contacts/    customers, suppliers, drivers, lorries
    fleet/       one truck payload, decoded three ways
    team/        who has access to this company, and as what
    inventory/   what is on each lorry, and who signed for it
    khata/       the running account at the pump, tyre shop, dhaba
    munshi/      ask about the books, or photograph a bill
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
- **The inventory roll-up reads `condition` and never a quantity.**
  `computeCompliance` counts how many items carry each condition, so an item
  recorded as `standard_qty: 4, actual_qty: 1, condition: 'good'` gets a
  `shortage_qty` of 3 **and a green lorry**. `AuditItem.withActualQty` settles
  the condition as the count changes, and the check form will not save a short
  line left on Good.
- **`/api/inventory/*` has no idempotency middleware.** Every other queued
  write lands on a route mounted with `requireIdempotency`; these are not, so
  the `X-Idempotency-Key` the outbox always sends is read by nobody. Checks are
  queued anyway — losing a count taken in a dead zone is worse than a rare
  duplicate, which is visible and deletable. **BE-16.**
- **`acknowledge` treats anything that is not `'outgoing'` as the incoming
  driver.** An omitted `role` is not a validation error: it stamps the incoming
  signature and closes the handover. The role is always sent explicitly.
- **The vehicle register is self-owned lorries only** — `listVehicles` filters
  `ownership: 'Self'`, and every dashboard KPI is scoped the same way. Said out
  loud on the screen, because a register that silently drops the hired half of
  a fleet reads as data loss.
- **`compliance_pct` divides by the whole fleet, not by the audited part.** Ten
  lorries, two audited, both green reads 20%. Shown only once half the fleet
  has been checked; the coverage figure carries the rest.
- **`POST /api/compliance/share` has `authenticate` and no `authorise`**, and
  never checks that `vehicle_id` belongs to the caller's tenant. `GET /:token`
  has no tenant filter either. Any signed-in user can mint a login-free public
  link to any lorry in the database — **BE-17**. The app cannot close that; it
  refuses to walk into it. `canShareCompliance` is the whole gate and it
  excludes outside parties outright.
- **The `full` share variant publishes whole documents.** `{ truck, driver }`
  are two `.lean()` reads with no projection, so a public page carries the
  driver's `current_balance`, `license_no` and address. Aadhaar is spared only
  because `aadhar_encrypted` is `select: false` — **BE-18**.
- **`SHARE_SECRET` defaults to a literal string** when the env var is unset, so
  where that fallback is live anyone can forge a share token for any
  `vehicle_id` with no account — **BE-19**.
- **A share link cannot be revoked.** `GET /:token` checks neither `expires_at`
  nor any active flag; the JWT's own 24-hour expiry is the entire lifetime
  control. The screen says so before it mints one.
- **Shop khata balances run the other way.** `cached.balance` is
  `total_credit - total_payment`, so **positive means you owe the shop** —
  the opposite of `Party.balance`. Shown unsigned with the direction in the
  label, as Contacts does.
- **`ShopKhataAccount` requires exactly one of `credit` and `payment` above
  zero**, enforced by a `pre('validate')` that throws a raw `Error` rather than
  a validation error. There is no message the server can show, so the form
  guarantees it.
- **A shop payment naming a lorry also writes a truck `Expense`** —
  `createShopExpense`, fire-and-forget, no rollback, no report, and only when a
  truck with that plate exists. Say so at the field, or it reads as double
  counting.
- **`enum: ENUMS.PAYMENT_TYPE` does not exist.** There is only `PAYMENT_MODE`
  in `_common.js`, so `ShopKhataAccount.payment_mode` and
  `PartyPayment.payment_type` have no enum validation at all — **BE-20**. Only
  the four values `PAYMENT_MODE_MAP` knows survive the mirror into Expenses.
- **Shop khata amounts are plain rupee `Number`s**, not Decimal128 strings.
  `Money.from` reads them; `KhataRepository._rupees` is the only place that
  converts back.
- **`/api/munshi` has `authenticate` and no `authorise`**, and `askMunshi`
  puts per-trip freight, hire cost and net profit for the whole company into
  its prompt — **BE-21**. `canUseMunshi` is `canSeeMoney` and is the only gate
  there is.
- **Munshi writes nothing.** `ask` and `upload` return a proposal; the expense
  exists only once the app posts it. Never render an action as a done deal.
- **A Munshi proposal can be un-postable** — the expense schema refines that a
  trip/lorry/driver expense names one, and the enrichment can come up empty.
  Check before queueing.
- **`sanitizeExpenseDate` silently falls back to today** when it cannot anchor
  a misread year, so a proposed date can be wrong with nothing to show for it.
- **A Munshi receipt is already on S3.** Pass `_attachment` through as
  `attachments`; handing the outbox a local file uploads a second copy.
- **The Munshi vision model rejects roughly >4 MB of base64** even though the
  route accepts 15 MB. Compress before upload.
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

558 tests. Decode tests pin the wire contract; widget tests pin rendered
geometry for the two layout traps above, which no decode test would catch.

`shell_tabs_test.dart` pins something subtler: the tab bar calls
`goBranch(i)` with the index into `kTabs`, so that list has to match the
branch order in `core/router.dart`, and nothing in the type system says so.

## Backend

Separate repo. Mobile-driven changes so far: pagination made opt-in (BE-03),
a transactional challan-to-expense endpoint (BE-04), four live security fixes,
and `cash_in` on money-overview.
