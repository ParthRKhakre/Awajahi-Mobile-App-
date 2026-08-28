# Changelog

Versions are `major.minor.patch+build`. The build number is what Android uses
to decide an upgrade, so it only ever increases.

## Phase 7 — Contacts & Fleet

Customers, suppliers, drivers and lorries behind one screen — the last
"Coming soon" card in the app.

The reason they are not one generic list is the balance. `Party.balance` is
computed as what the customer still owes, so positive means **they owe us**.
`Driver.current_balance` carries the opposite convention, commented on its own
model as "Positive = we owe, Negative = driver owes". Showing both as
"Balance ₹5,000" would tell an owner to chase money they actually owe, so the
direction travels with the number and the figure is shown unsigned — the
label carries the sign. Amber appears only where there is money to collect.

Lorries read the fleet cache that Challans and Compliance already keep, so
that list costs no request and works from first launch. The other three
arrive whole (BE-03 made paging opt-in) and are cached, so searching is a
local scan and works with no signal.

## Phase 6 — Money & Reports

Money overview with period chips and a spend donut, the transactions list,
and one renderer that covers every report.

Two of board 14 and 15's standing caveats are now obsolete, because the
backend they warned about was fixed on the way here:

- "Net is indicative" -- the only figure the server offered folded trip
  freight in alongside the payments that collect it. It now returns `cash_in`,
  so the screen shows the honest number and the caveat appears only against a
  server old enough to lack it.
- "Cache hard for 15 minutes because the endpoint is slow" -- BE-03 made the
  non-search path paginate in Mongo. The list pages normally now. The search
  path still loads everything, which is why this screen filters and never
  searches.

Reports are read from `GET /reports` rather than hardcoded. Each declares its
own columns with types, so one screen renders all of them and a report
registered on the server appears without an app release. Rows are laid out as
cards, not a table: five columns on a 360dp phone is a horizontal scroll
nobody reads.

Money out is never red. Direction is carried three ways -- the sign, the
arrow, and green only on the incoming side -- so it survives sunlight and
colour blindness. Red on that list means a voided entry and nothing else.

## Phase 5 — Capture

The **+** sheet, add-expense with a camera-first flow, and record-payment.
Everything queues through the outbox, which has had the presign path since
Phase 0 and had been waiting for a caller: it presigns, PUTs to S3, persists
the returned `s3_key` and only then sends the JSON, so a retry after the
upload succeeded re-sends the row without re-uploading the photo.

Not blocked by BE-01 after all. The presign flow rides the same cookie
session that document upload already proved works; nothing here needs a
mobile token path.

`POST /expenses` is Zod-validated with a `.refine` on top: a trip expense
must name a trip, a truck expense a truck, a driver advance a driver. The
form knows those rules rather than discovering them, and only the linkage a
category actually demands is sent -- the others are absent, not null.

The camera opens first because the bill is what gets lost; the amount is
still in your head five minutes later. Skip is prominent, because forcing a
photo to log a ₹300 toll makes people stop logging ₹300 tolls.

## Phase 4 — Trips

Trip list with search, status filters and infinite scroll; detail with the
six-rung timeline and a money receipt; the charges, payments, expenses and
docs tabs; the one-step status advance; and create-trip in three steps.

The list is the only place infinite scroll is safe -- `GET /trips` is the one
list endpoint that paginates properly. It de-dupes by id, because a row
inserted server-side between two page fetches shifts everything down and the
same trip arrives twice.

The timeline is read-only. `PATCH /trips/:id/status` is strictly forward,
exactly one step and irreversible, so the only way to move is the button at
the bottom, which names the step and asks first.

The money card sums what is on screen rather than reading `/pnl`, so the
arithmetic a reader can do with their eyes always agrees with the total, and
it stays truthful with no signal. Deducted charges get their own line -- the
design's receipt omits them, and without that line the figures do not add up.

The three ledgers come from three collections with three money types on the
wire: charges and payments are plain Numbers, expenses are Decimal128 that
serialises to a String. Each is gated on a different permission, so they are
fetched independently and a 403 on one says so rather than showing an empty
tab that reads as "nothing here". The docs tab reads the document library the
app already keeps, so it costs no request and works offline.

Create validates against the server's own rules before it posts -- party,
start date, FM number and a lorry, plus a supplier and a hire cost above zero
for a hired one -- so nothing is submitted only to come back as a 400 listing
what was missing. Switching between own and hired clears the lorry, since
availability is scoped by ownership.

## 0.5.2+3 — 28 Aug 2026

First run against a real production account, which is what surfaced these.

- **Challans offered "Check all lorries" on an account with no lorries.**
  That button starts a fleet-wide lookup billed per vehicle. Compliance
  already distinguished the no-fleet case; Challans now matches it and drops
  the button entirely when the fleet is empty.
- Documents drew a filter row reading "All 0" and a sort note above its own
  empty state — three pieces of furniture describing nothing.
- The More tab's content ran under the floating action button, half hiding
  the permission chips.

Also verified on the real account: login, the session surviving an in-place
upgrade, and every screen decoding genuinely empty API responses without
error.

## 0.5.1+2 — 28 Aug 2026

Fixes found by exercising the first code-shrunk build.

- Photos under a megabyte read "0.0 MB of 5 MB", which looks like the
  attachment failed. Sizes now scale B / KB / MB.
- The document name and attachment chip were prefilled with image_picker's
  temp filename (`scaled_d4711691-8f5e-…`). A camera or gallery pick now
  suggests "Photo 28 Aug".

Verified under R8 that file_picker, image_picker and flutter_image_compress
all survive shrinking.

## 0.5.0+1 — 27 Aug 2026 — first customer preview

**The release build had no network at all.** Flutter declares
`android.permission.INTERNET` only in its debug and profile manifests. Every
release APK before this one was the preview harness, which points at a dead
port deliberately — so a total network blackout and an intentional dead port
produced the identical screen, and the gap stayed invisible.

- Release signing with a generated upload key; falls back to the debug key
  when `key.properties` is absent so a fresh clone still builds.
- `--split-per-abi` + R8 + resource shrinking: 59.6 MB → 21.4 MB (arm64).
- Real app icon, adaptive icon, and a dark branded launch screen replacing the
  default Flutter logo and white flash.
- Unbuilt tabs say "Coming soon" instead of leaking internal roadmap notes.

## Phase 3 — Home

Fleet and trip KPIs, money in/out/net, receivables with a four-band ageing
meter, an expiry alert that names the lorry and the paper, and the activity
feed. Day-one checklist for a new account.

Two figures corrected on the way: the server's `money_in` double-counts
freight already paid for (the app reads `cash_in`), and
`documents_expiring_30d` is a lorry count over three of six expiry fields, so
the alert reads local compliance data instead.

Two layout defects that release mode hides: `CrossAxisAlignment.stretch` in a
ListView silently aborted the sliver layout and dropped every card below the
KPI row; childless `ColoredBox` meter segments collapsed to zero height.

## Phase 2 — Documents

Library grouped by owner, upload through the outbox as multipart, viewer with
rename, share, delete and open.

Share was sending no `mode` and reading the wrong response field, so it always
failed. Open launched a cookie-authenticated endpoint in the system browser,
which is a guaranteed 401 — bytes now come down through the authenticated
client.

## Phase 2 — Compliance

Six expiry dates per lorry with API-vs-typed provenance, blacklist reasons,
expiring-soon buckets, EMI and service reminders. The data was already in the
truck payload and never read.

## Phase 1 — Challan

Pending fines across the fleet, per-lorry sync with the 30-day cache, detail,
and "already paid — log it", which books the fine against the lorry in one
transaction (BE-04).

## Phase 0 — Foundation

Theme from the design tokens, `go_router` shell, Dio with a cookie jar, the
full auth flow, Drift cache, the outbox with idempotency keys, and error
mapping across five server envelope shapes.

Known gaps carried forward: no tenant-switcher UI (F0-10) and no crash
reporting (F0-17, removed — Sentry's Kotlin version conflicts with AGP).
