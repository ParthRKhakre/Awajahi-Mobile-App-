# Changelog

Versions are `major.minor.patch+build`. The build number is what Android uses
to decide an upgrade, so it only ever increases.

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
