# Changelog

Versions are `major.minor.patch+build`. The build number is what Android uses
to decide an upgrade, so it only ever increases.

## 0.16.0+33 — 10 Nov 2026

- **Bill camera readable in light mode.** The "Snap the bill" title and the
  shutter button's camera icon were dark on black / white on white when the
  phone is in light mode. Both are now white on black and black on white.
- **Driver trip card:** the arrow between From and To sits under the city
  names instead of floating in the middle of the card.

## 0.16.0+32 — 10 Nov 2026

- **Contacts in More.** Customers, suppliers, drivers and lorries now open
  from More for any role that can read one of those lists. Before, the only
  way in was a Home tile shown to roles that read customers, so a role
  without Home, or with drivers and lorries only, could not reach them.

## 0.16.0+31 — 10 Nov 2026

**Drivers first, and the team sheet's Mobile list done.** A driver's login
now opens on a screen built for him, in Hindi. Every item on the "Mobile"
tab of the Awajahi V2 pipeline sheet is in the app. Fuel prices and
custom-role editing are switched off until backend `fix/security-stage-d`
is deployed (F-164).

- **Driver home** (a login linked to a `DRV-` driver record): his current
  trip as one big card — route, status, lorry, LR, weight, e-way bill days
  left — with **Navigate** (Google Maps) and the trip. Big **Diesel, Toll,
  Food, Repair** tiles open the camera for the bill with the expense already
  set on that trip. **Lorry papers** opens the lorry's folder; **Help** calls
  112, the highway helpline 1033 or Awajahi support. Hindi by default, one
  tap for English, remembered on the phone. Never shows freight or money.
  Status updates and paper uploads appear for a driver once the server grants
  them (driver plan item B2); until then he is told to ask the office.
- **Share to Awajahi** from the gallery, WhatsApp or Files: a bill becomes an
  expense with it attached; papers go to Quick upload (up to 20) or the
  document library. (#27, #28)
- **Trip cards show Profit or Loss** beside Freight. (#26)
- **Delete a trip** from its ⋮ menu; refused, with the reason, while in
  transit or unloading or once invoiced. (#30)
- **Bank account on an expense** for bank, UPI and cheque; the default
  account is preselected. (#32)
- **Login remembers** the last email or mobile; the password is offered to
  Android's password manager, never stored by the app. (#29)
- **Hidden for now (F-164):** today's fuel prices and creating or changing
  custom roles.

## 0.15.0+30 — 18 Oct 2026

**The web-parity backlog.** Bank statement import, bulk import from Excel
(and deleting several lorries), bulk trip upload, custom roles, and
inventory history and checklists. Works with backend `main` as of PR #72
(f88743a); no server change needed. Server issues found: BE-37 (anyone who
may edit roles can give themselves everything — urgent before staff get
that grant), BE-38 (the web's inventory reports have no server), BE-39
(premium is granted free to whoever asks; the phone's upgrade, F-162, is
held for a decision).

- **Import a bank statement** (Money → To approve → import): choose the
  account and the statement — CSV, Excel or PDF, even a locked PDF (it asks
  for the password) — and the server reads every line. Untick what is not the
  business's; the rest arrive in To approve as drafts, money out as expenses
  and money in as payments, and nothing is on the books until approved.
- **Import from Excel** (Contacts → ⋮ → Import…, and Shop khata → import):
  load many customers, suppliers, drivers, lorries or shops from one
  spreadsheet (or a PDF, except drivers). The server suggests which column
  is which; each field shows its match and an example value to check, and a
  missing required one must be chosen before anything is added. The result
  lists every row left out and why. **Delete several lorries** (Lorries →
  ⋮) removes the ticked ones at once; any with an active trip or expenses
  are kept, and the app says so.
- **Upload trips** (Trips → upload): many trips from a spreadsheet (check
  which column is which first) or from a photo or PDF of the trip register.
  Each row is checked against the company's customers, lorries, drivers and
  suppliers and marked ready, warning or to fix, with the reason. Tap a row
  to correct it and it is checked again; **Add** creates the ready trips.
  Uploads wait on the server, shared with the web, until every row is done,
  and adding again never makes a trip twice.
- **Roles** (Team → Roles): every role, what it reaches and how many people
  have it. The owner can make a role — blank or starting from another — and
  tick what it may see, add, change, delete, export and share, change a
  role (a built-in one becomes the company's own copy), and delete one
  nobody has. The owner and admin roles are shown but never changed from
  the phone, and nobody else edits roles here (BE-37).
- **Inventory history and checklists** (Inventory → history / checklists):
  every check, handover and checklist change across the fleet, newest first,
  coloured by how it went and filtered by kind; and the checklists lorries
  are checked against — make one, change its items and quantities, or
  delete it. (The web's inventory reports page asks the server for reports
  it does not have, so there is nothing to bring across yet: BE-38.)

## 0.14.0+29 — 18 Oct 2026

**Reports and tools.** The freight memo, report charts and downloads, the
full activity log, AI decision history with undo, tolls and fuel prices,
and the loan EMI calculator. Works with backend `main` as of PR #72
(f88743a); no server change needed. Server issues found on the way:
BE-32 (the web's report PDF stops at 200 rows), BE-33 (activity search),
BE-34 (the web's AI undo leaves the expense behind), BE-35 (made-up fuel
prices — urgent before customers rely on them), BE-36 (saved EMI quotes).

- **Freight memo** (a trip → the memo icon): make the trip's freight memo
  (FM) on the phone. It fills in the company, challan/FM number, route,
  lorry, driver, freight (the hire cost on a hired lorry), advance, materials
  and the loading and unloading times; every field can be changed. **Save
  draft** keeps it for later, **PDF** shares an A4 memo laid out like the
  web's — with the driver's expense ledger and summary from the trip's
  expenses — and **Finalise** locks it and marks the trip's FM done. Memos
  are shared with the web either way. Only for roles that may see money.
- **Report charts** (Money → Reports): each report opens with its headline
  figures and bar charts, as on the web. Receivables shows the total owed,
  overdue, not yet due and received this period, with ageing and who owes
  the most; Trip P&L shows revenue, expenses, net, margin and the average
  per trip, with P&L by trip; Driver advances shows what is still with the
  drivers; Truck costs charts cost by lorry. Headline figures cover the whole
  period; charts say when they show only the page on screen. Reports also
  gained the web's period choice (this month, last month, last 3 months,
  this FY…) and page arrows.
- **Download a report** (any report → download): **Excel** or **CSV** of
  every row, made by the server — a big report is built in the background
  and arrives when ready — or a **PDF** drawn on the phone with the headline
  figures, every row (up to 2,000, fetched 200 at a time) and the totals.
  Each opens the share sheet, for WhatsApp, email or Files. For roles that
  may export reports.
- **Activity log** (Home → Recent activity → See all): everything the
  server has recorded for the company, newest first, with who did it —
  search it, filter by kind, and it loads more as you scroll. Today the
  server records invoice events only; the other filters say so rather than
  looking broken.
- **AI decisions and undo** (AI inbox → history): every AI-read file that
  was approved or rejected, when, what it filed, and why it was turned down.
  **Undo** sends it back to the inbox — and for an approved one, first
  deletes the expense it booked or the document it filed, so deciding again
  does not count it twice (the web's undo leaves it behind: BE-34). Needs
  the delete permission for what it removes.
- **Toll and diesel** (More → Toll and diesel): pick a route and the lorry's
  axles to see the tolls, the plazas, the distance and the driving time; the
  diesel for the run is worked out from the lorry's own mileage and price —
  the price starts as today's where the run begins — and added to the tolls.
  **Today's fuel price** looks up diesel and petrol for a city (or its
  state). When the price service has no real figure the app says so: the
  server makes one up from the place's name in that case, and always for
  CNG (BE-35), so those are never shown.
- **Loan EMI** (More → Tools → Loan EMI): the EMI, total interest and total
  to pay for a lorry loan, flat or reducing, with the same maths as the web.
  A flat quote also shows the reducing rate it really equals. Add up to three
  lenders' quotes to see them side by side, with the cheapest marked and how
  much more each of the others costs, and a year-by-year split. Owners can
  save a quote or a comparison and reopen it; saved ones are shared with the
  web.

## 0.13.0+28 — 18 Oct 2026

**Onboarding and money admin.** Sign up from the phone, the company's bank
accounts, approving drafts in bulk, more on vendor bills, and the driver's
licence photo. Works with backend `main` as of PR #72 (f88743a); no server
change needed. Two server issues found on the way: BE-30 (urgent — an invite
to an existing number resets that account's password) and BE-31 (paying a
vendor bill as an expense cannot be safely retried).

- **Create an account** (login → New to Awajahi?): a new transporter signs
  up with their name, company name, email, mobile and a password (10+
  characters, a capital and a number, as the server requires), and is
  logged straight in as the owner. The login screen also tells invited staff
  how to accept: log in with the email and temporary password from the
  invitation, then set their own (the app already asked for that).
- **Bank accounts** (More → Bank accounts): every company account with its
  holder, IFSC, branch and the opening, current and closing balances as last
  typed in. Whoever manages money can add one, edit it, make it the default
  or switch it off (past entries keep it); others see the list only. Numbers
  are masked everywhere, never cached, and an edit sends a new number only
  when one is typed. Until the backend's route-permissions PR is merged, the
  app's role check is the only one on these writes.
- **To approve** (Money → To approve): every draft waiting for approval —
  bank-statement lines first, then other drafts, money in and out. Tick any
  (or Select all) and **Approve** puts them on the books in one go, or
  **Reject** deletes them; the bar shows how much is going out and coming in
  before you decide. Needs the role that may update expenses, as on the web.
- **Vendor bill extras** (Money → Vendor bills): saving a bill whose
  number the vendor already has asks first ("Already added?"). A lorry-hire
  bill can name the hired-lorry trips it is for; picking them fills the
  amount and lorry when those are blank. A bill shows the expenses that paid
  it, each can be unlinked, and **Link an expense that paid it** offers recent
  unlinked expenses with the vendor's first. **Record a payment** now logs
  the expense too by default (switch it off to only mark the bill paid). That
  call cannot be safely repeated on the server, so after a dropped signal the
  app says to check the bill rather than retrying (BE-31).
- **Driver licence photo** (Contacts → a driver): the profile shows the
  licence photo, full size on a tap, and whoever may edit drivers can take
  or replace it from the camera or gallery. It is shrunk to fit the server's
  5 MB limit and shared with the web.

## 0.12.0+27 — 18 Oct 2026

**Faster trip and expense entry.** The company's own expense heads, trip
templates, reading the e-way bill from a photo, splitting a bill, and trip
drafts — all shared with the web. Works with backend `main` as of PR #72
(f88743a); no server change needed. Templates are per person on the server
(BE-28); drafts are per company.

- **Expense heads** (Add expense): the company's own heads and categories,
  added on the web, sit beside the built-in ones; "yours" marks them. **Add a
  head** types a new one, uses it at once and saves it to the company's list
  for the web and the next expense. A company category needs no trip, lorry
  or driver, like Office. Both lists are cached, so the form still offers
  them with no signal.
- **Trip templates** (New trip → bookmark): pick a saved template and the
  customer, route, own or hired lorry, supplier and hire cost, driver,
  billing type and rate, weight and notes fill in; the date and the FM, LR
  and e-way bill numbers stay for you to type. Save the form as a template
  from the same sheet. Shared with the web's templates, key for key. The
  server keeps templates per person, not per company (BE-28), so the owner
  and staff each see their own.
- **Read the e-way bill from a photo** (New trip → More details → Read it
  from a photo or PDF): the server's AI reads the number and validity and
  fills them in where the form is still empty, saying so and asking for a
  check when it is unsure. The paper is filed on the trip once it is made,
  as the web does. On a trip's e-way bill card, a photo the server could not
  read is now read by the AI too, and the typed form opens filled in for
  the person to check and save. Each paper read is one AI call on the
  server.
- **Split a bill** (+ → Split a bill): one bill — total, how it was paid,
  date, photo — shared across 2 to 20 lorries, trips, office heads or
  company categories. "Share the rest equally" does the common case in a
  tap. Lines that add up to less than the bill are fine (the rest is booked
  as Unallocated under Office, and the screen says so first); more is
  refused. Queued like any expense, so it works with no signal and the
  photo uploads first.
- **Trip drafts** (New trip → save icon, or the drafts icon to resume):
  park an unfinished trip and finish it later, on the phone or the web —
  same drafts, same fields. Closing a started trip asks "Save as a draft?"
  as the web does. Resuming and saving again updates the same draft, and
  making the trip deletes it. The server keeps a draft 30 days after its
  last save.

## 0.11.0+26 — 18 Oct 2026

**Invoicing from the phone.** Company details, making an invoice from
trips, and the invoice and bilty as PDFs — plus the two web changes of 17
Oct (phone + password login, lorry purchase value). Works with backend
`main` as of PR #72 (f88743a); no server change needed.

Two things are owner-only until the backend is fixed: company settings
(BE-24: `/company` is the signed-in user's record, not the active
company's) and making an invoice (BE-26: an invoice made from a staff login
is saved under that person). PDFs work from any login.

- **Company settings** (More → Company): name, legal name, GSTIN, PAN, phone,
  email, address and the bank details printed on invoices, plus the logo,
  signature and stamp. Says which images are still missing before invoices
  can be made, as the web does. Edits send only the fields that changed, as
  dotted paths, so saving the city cannot blank the rest of the address.
  Signature and stamp photos are converted to PNG under 500 KB on the phone.
  Shown only in the owner's own company: the server's `/company` is the
  signed-in user's record, not the active company's (BE-24).
- **Make an invoice from trips** (Invoices → +): pick the customer, one of
  the routes their unloaded, uninvoiced trips ran on, and the trips; choose
  pro forma or tax invoice, GST (0–28%), due date (15 days by default) and
  notes. Freight, charges, GST, total and advances are worked out the way the
  server works them before anything is saved. A tax invoice asks before it
  takes a number. A retry after a dropped connection cannot make it twice.
  Owner's own company only for now: the server saves an invoice made from a
  staff login under that person instead of the company (BE-26).
- **Invoice as PDF** (open an invoice → Share as PDF): the web's freight
  invoice layout — logo, company and customer details, a line per trip, bank
  details beside the totals (IGST, or CGST + SGST within a state), the amount
  in words, signature and stamp — shared to WhatsApp or anywhere. Works from
  a staff login too: the company details come from the trip's invoice
  preview, which reads the active company.
- **Bilty** (trip → receipt icon): the lorry receipt, filled from the trip,
  the customer and the company, editable, as four landscape copies
  (consignor, consignee, office, driver). Share it, or save it under the
  trip's documents. Blank fields print blank — the web prints another
  transporter's sample details in any empty field (BE-27). A role that may
  not see money prints TO BE BILLED.
- Adds the `pdf` package and two small static Inter fonts for PDFs (the
  release APK grows by about 1.8 MB).
- **Log in with a mobile number and password**: the password login's box is
  now "Email or mobile number", as on the web since 17 Oct. A number however
  it is written (`98765 43210`, `+91 98765 43210`, `091-…`) goes up as
  `+91` and ten digits. Needs the server from backend PR #72; an older one
  answers a number with "invalid credentials". Forgot password still needs
  the email.
- **Lorry purchase value and date** (lorry → Edit; shown on the lorry
  screen), new on the web on 17 Oct. Company money, so shown, edited and sent
  only for a role that may see money; an edit by anyone else leaves both
  untouched. An empty value clears it.
- Crash reports now carry the right version. `CrashReporter.appVersion` had
  stayed at 0.9.17+21 through 0.9.18–0.10.0; a test now fails if it and
  `pubspec.yaml` disagree.

## 0.10.0+25 — 16 Oct 2026

**Settle customer invoices from the phone.** Works with backend `main` as it
is; no server change needed.

- **Record payment** on a due or part-paid invoice (needs `invoices:update`).
  Apply money the customer already paid on account, or record a new payment
  and apply it in one go (needs `party_payments:create`). Part of a payment
  can be applied; the rest stays on account. A new payment bigger than the
  invoice applies what is owed and leaves the rest on account.
- **Close for less** with a reason — TDS deducted, damage or shortage, late
  delivery penalty, rate dispute, rounding, or other with a note — and the
  gap is written off. Not offered on invoices that have payments on their
  trips; close those on the web.
- The invoice sheet now shows **Settled** separately from **Received on
  trips**.

Payments made against a trip are never offered for settling: the invoice
already counts them, and settling them too would count them twice. If a new
payment is saved but applying it fails, it stays on the customer's account
and the next tap only retries applying it.

Deleting an old shop khata payment now says so when the server could not
tell which expense to void, instead of a plain "Deleted." (needs the backend
fix on `fix/khata-delete-expense`; older servers behave as before).

## 0.9.20+24 — 15 Oct 2026

**Catching up with backend `main` at 58587c8.** None of this needs the
unmerged `fix/route-permissions` branch. Each change is its own commit.

- **Delete a shop khata line.** Tap a line on a shop's ledger for the detail
  and, with `shop_khata:delete`, Delete. The confirm says what else moves:
  deleting a payment puts the amount back on the balance, marks the credit
  it paid off as unpaid again, and voids its expense. A credit with anything
  paid against it cannot be deleted; delete those payments first.
- **Every shop payment now reaches Expenses.** The server books each one, as
  a truck expense when the lorry plate matches and an office expense
  otherwise. The entry form and ledger rows say so.
- **Attach a bill to an existing expense** from its transaction sheet, by
  photo or from the gallery. Queued, so it works with no signal. Bills
  already on the expense are kept.
- **Bills from a shop.** A shop's ledger links to the vendor bills filed
  under it, and a bill added from there is filed under the shop.
- **Login fix:** pasting `+91 98765 43210` into the phone field used to give
  `9198765432` and send the OTP to the wrong number. It now gives
  `9876543210`.

The outbox now sends queued PATCH and PUT rows as what they are; every row
went out as POST before, which did not matter until something queued a PATCH.

## 0.9.19+23 — 15 Oct 2026

**Fix: editing a lorry's papers wiped the rest of them.** Saving one expiry
date on Compliance, saving EMI or service reminders, or saving chassis and
engine for challan sync replaced the lorry's whole compliance record. The
other expiry dates, the challan history, blacklist status and reminders were
all reset. This has been true in every build with those screens. Now only the
field you changed is saved.

What was already wiped cannot be brought back from the phone. Dates from the
compliance service return on its next refresh; dates and reminders typed by
hand need to be entered again, and challans re-synced.

## 0.9.18+22 — 14 Oct 2026

**Level with the web app.** Most of what the web does day to day can now be
done from the phone. Each change is its own commit with the detail. In brief:

**Trips**
- **Shortage or damage at unloading.** Marking a trip Unloaded asks whether
  anything was short or damaged: loaded and delivered quantity (shortage
  worked out), damaged count, claim, receiver's remarks and photos. The photos
  file to the trip's Docs tab when there is signal.
- **Undo a step** from the ⋮ menu, and **tap a step on the timeline** to fix
  the date it happened.
- **Charges**: add, edit and delete. **Hire tab** on a hired lorry's trip, to
  pay its owner. **Profit card** under the receipt: freight, lorry hire,
  expenses, profit or loss and margin.
- **E-way bill card**: the number and the days it has left, amber on the last
  day and red once expired. Attach the PDF (the number is read off it) or type
  the number.
- **Bilty center** (receipt icon on Trips): find any LR by number, customer,
  lorry or e-way bill.
- The loading slip's driver name and phone show in Details.

**Contacts and fleet**
- **Driver list fixed.** It was reading the server's answer wrong and showed no
  drivers, which also emptied every driver picker.
- Customers, suppliers and drivers **open** (balance, call, WhatsApp, GSTIN,
  licence expiry) and can be **added and edited**, lorries too.
- **Driver availability**: on a lorry, on the bench, off duty.
- **Lorry screen**: live position, fuel and AdBlue, trip progress, today's km
  and diesel (fuel lost while standing is flagged), and a fill-up log for km
  per litre.
- Customers' phone numbers show. They never did.

**Money**
- **Invoices**: outstanding and overdue, approve a pro forma, void.
- **Vendor bills**: photograph a bill and the AI fills the form; record
  payments against it.
- **Statement** on each customer, supplier, driver and lorry.
- **AI inbox**: approve or reject what the AI has read.
- Move money and To a driver send a repeat-safe key, so a second tap after a
  timeout cannot book them twice once the backend fix below is live.

**Backend fixes these rely on**, on the `awajahi_v2` branch
`fix/route-permissions` (not yet merged): role checks on `/bank-accounts`,
`/quick-upload` and `/ai-queue`; repeat-safe contra and party-to-driver;
split payments saved all or nothing; vendor bills filed under the company
rather than the member who added them.

## 0.9.17+21 — 4 Oct 2026

**Catching up with the backend.** Eight changes that bring the app level with
backend `main` at 44c1bac. Each is its own commit with the detail. In brief:

- **Transaction numbers.** Every transaction and trip-ledger row shows the
  `txn-00012` reference the web app shows, so people quoting one to each other
  mean the same row.
- **Bank account on each transaction**, with the IFSC in the detail sheet.
  Shown only to a role that can see bank details. Numbers are masked on
  arrival and the list is never cached.
- **On-account payments.** Record payment → On account takes money from a
  customer against no trip, to be applied later (on the web).
- **Tap a transaction** for a detail sheet, and delete it from there. A line
  of a pair or split deletes its whole group, and the sheet says which group.
- **Move money** between the company's own accounts (contra), and **To a
  driver** on Record payment for a customer who paid the driver at unloading.
  Both are sent immediately and need signal: the server cannot yet recognise a
  repeated request, so a queued retry could book them twice.
- **Document count** on a trip's Docs tab. When the server holds more than the
  phone shows (freight memos, papers not yet synced), the tab says so.
- **Quick upload**, on the + sheet. Up to 20 photos or PDFs, read and sorted
  by the server. Bilties, PODs, e-way bills and challans are filed, optionally
  against a suggested trip. Bills open Add expense, filled in, with the bill
  attached. Lists of drivers, lorries or parties are pointed at the web app.
- **Split a payment** across several of one customer's trips, from Record
  payment → For a trip → Split across another trip. Shares fill themselves and
  the save waits until they add up. Deleting any line removes the whole split.
  Before this fix it removed only that one line.

**Backend issues these depend on, still open in `awajahi_v2`:**

- `/bank-accounts` has no `authorise()`. Any member can list (full numbers and
  balances), create and edit accounts through the API. The app hides it from
  roles that should not see it, but the server does not.
- `/quick-upload/analyze` and `/confirm` have no `authorise()` either.
- `/expenses/contra` and `/expenses/party-to-driver` lack the idempotency
  middleware, which is why they cannot be queued offline.
- `/payments/split` saves its lines without a transaction. A failure partway
  leaves the earlier lines saved, and a retry cannot succeed.

## 0.9.16+20 — 28 Sep 2026

**Munshi, on the phone.** More grew a thread you can ask about the books, and a
camera button that turns a photograph of a bill into a filled-in expense.
`GET /munshi/counts`, `POST /munshi/ask` and `POST /munshi/upload`.

**Munshi proposes and records nothing.** `askMunshi` and `uploadReceipt` both
end at `res.json({ type, text, action })` — no expense exists until this app
posts one. So every proposal arrives as a card with an explicit button, and
that button queues `POST /expenses` through the outbox: the same route, the
same idempotency key and the same pending row as an expense typed into the
capture sheet. Munshi is a way of filling the form, not a second way of writing
to the books.

**A proposal can be one the server would refuse.** The expense schema refines
that a trip expense names a trip, a lorry expense a lorry and a driver advance
a driver. Munshi's enrichment tries — resolving a plate to a `truck_id`,
adopting the only active trip — and can legitimately come up empty: a diesel
bill for a lorry with nothing running has nothing to attach to. The card checks
before it offers, and says what is missing, rather than queueing a write that
is a guaranteed 400 an hour later in the pending list.

**The receipt is already on S3 by the time you see the card.** `uploadReceipt`
stores the bytes before it answers and returns the key, so confirming passes
`attachments` straight through instead of handing the outbox a local file —
which would upload a second copy and orphan the first.

**The date is the field to check.** `sanitizeExpenseDate` repairs a misread
year where it can and silently falls back to **today** where it cannot, so a
bill from three months ago can arrive dated this morning with nothing to show
for it. The card says so above the button.

**BE-21.** `munshiRoutes.js` mounts `authenticate` and no `authorise`, and
`askMunshi` builds its prompt from the whole tenant — every truck, driver,
party and supplier, this month's category totals, the last twenty-five
transactions, and for each active trip the freight it was booked at, the hire
cost, the expenses so far and the net profit. That is the set of figures 0.9.9
spent a release keeping from outside parties, and a supplier with a login could
ask what we made on its own loads. `canUseMunshi` is `SessionAccess.canSeeMoney`
— both halves of the ledger and not entity linked — and it is the only gate
that exists until the route gets one of its own.

Two smaller truths said on screen rather than discovered: each question is
answered on its own, because the endpoint keeps no history and re-reads the
company data every time; and a bank statement returns
`intent: 'import_bank_statement'`, which the phone cannot action — the importers
are desktop flows — so it is reported rather than rendered as a card that does
nothing. Photos are compressed before upload: the route caps at 15 MB but the
vision model behind it rejects a base64 payload over roughly 4 MB, and base64
inflates by a third.

536 tests to 558.

## 0.9.15+19 — 28 Sep 2026

**The running account at the shop.** More grew Shop khata: every shop the
company holds an account with, what each one comes to, the ledger behind it and
the two kinds of line that move it. `/api/shop-khata` throughout, gated on
`shop_khata`, which was already in the resource list with nothing reading it.

**Positive means you owe.** `recalcShopCachedBalance` is `total_credit -
total_payment`, so a positive balance is debt — the opposite of `Party.balance`,
where positive means the customer owes us, and the same as
`Driver.current_balance`. Three conventions across four screens is exactly how
an owner ends up chasing money they actually owe, so the figure is shown
unsigned and the label carries the direction, the same reading Contacts settled
on. Paying more than was taken is allowed by the arithmetic and reads as "Owes
you" rather than as a minus sign.

**The server has no field for the kind of a line.** It infers one from which of
`credit` and `payment` is above zero, and `ShopKhataAccountSchema.pre('validate')`
**throws a raw `Error`** — not a validation error — unless exactly one of them
is. So there is no message the server could show for a zero or a both-set line,
and the form is what guarantees the rule: a segmented control that can only
produce one of the two, and an amount check before anything is queued.

**These writes carry their own idempotency key.** This route group mounts no
idempotency middleware either, so the header the outbox sends is read by
nobody — but `ShopKhataAccount` has an `idempotency_key` field under a unique
sparse index, and `postTransaction` spreads `...req.body` into the document. A
key placed in the body is therefore stored and Mongo refuses the duplicate. A
replayed ledger line is impossible rather than merely unlikely, which is the
right trade for money; the cost is that a replay after a lost response fails
loudly although the first attempt landed, and for a ledger that is the safe
direction.

**Naming a lorry on a payment is not a note — it is a second record.**
`postTransaction` calls `createShopExpense` fire-and-forget when a payment
carries `lorry_number`: if a truck with that plate exists, an `Expense` is
written against it with the original credit's reason as its sub-category. It
does not roll back and it is not reported. The form says so where the field is,
and the ledger row says it again, because an owner who does not know will find a
truck expense they never typed and assume something is double counting. The
wording hedges deliberately — the mirror only fires when the plate matches, and
the app cannot see whether it did.

**BE-20.** `ShopKhataAccount.payment_mode` declares `enum: ENUMS.PAYMENT_TYPE`,
and there is no `PAYMENT_TYPE` key in `_common.js` — only `PAYMENT_MODE`.
Mongoose reads `enum: undefined` as no validator, so the field accepts any
string. `PartyPayment.payment_type` has the same declaration and is
`required: true`. The app offers exactly the four values `PAYMENT_MODE_MAP`
knows, since everything else is silently mapped to `cash` on the mirrored
expense.

Ledger pages fifty at a time, newest first, and a refresh always reloads page
one — a refresh happens because a line was posted, and the new line is on page
one by definition. Adding a shop is the one write here that needs a connection:
the entry behind it has to attach to a `shop_id` that exists.

514 tests to 536.

## 0.9.14+18 — 28 Sep 2026

**A lorry's papers, without handing over the phone.** The compliance screen for
one lorry grew a share control: `POST /api/compliance/share` mints a link that
opens the web app's public page, and the app passes it on through the share
sheet or the clipboard. The case is a roadside check — an officer wants to see
the permit and the insurance, and nobody wants to give up their phone.

**The screen is slow about it on purpose.** One control publishes company data
to anyone who gets the URL, so what travels is spelled out before the button
rather than after. The two variants are very far apart: `basic` is three
hand-picked fields — plate, driver name, driver phone — while `full` answers
`{ truck, driver }` as two whole `.lean()` documents with no projection. That
second one carries every expiry date and its API/MANUAL source, blacklist
status and reasons, and on the driver the licence number, address, alternate
phone and the running balance with the company. Aadhaar is the one thing it
does not carry, because `aadhar_encrypted` is `select: false` on the schema.
Basic is the default, the exposure text lives on the enum so it cannot drift
from the value that produces it, and the warning says the three things that are
not obvious: no login, 24 hours, and no way to cancel it early.

**Outside parties cannot mint one.** `compliance.share.routes.js` mounts the
endpoint behind `authenticate` and **nothing else** — no `authorise` — so the
app is the only gate that exists. `canShareCompliance` is `compliance:read` and
not entity linked, the second half being the one that matters: without it a
supplier with a login would have a one-tap way to publish a customer's lorry
papers, balances included, on a URL that needs no password. Same rule the 0.9.9
money gates are built on, for the same reason.

**Three server findings, raised rather than worked around.** The app cannot fix
any of them from here:

- **BE-17** — the mint endpoint never checks that `vehicle_id` belongs to the
  caller's tenant, and `GET /:token` reads `Truck.findOne({ truck_id })` with no
  tenant filter either. Any signed-in user can mint a public link to any lorry
  in the database, including another company's.
- **BE-18** — the `full` variant returns the whole driver document. A public
  page should not carry `current_balance`, `license_no` or a home address; the
  read wants a projection.
- **BE-19** — `SHARE_SECRET` falls back to the literal
  `'compliance-share-secret'` when the env var is unset. Where that fallback is
  live, tokens can be forged for any `vehicle_id` with no account at all.

`TruckCompliance` now carries `truck_id`. Every other compliance call addresses
a lorry by its plate, because `PUT /api/trucks/:truckNo` does; this is the one
endpoint that wants `vehicle_id`, and a cache old enough to predate the field
gets told to refresh rather than posting a null.

The driver picker moved to `ui/widgets/driver_picker.dart`, shared with the
handover form rather than owned by it.

501 tests to 514.

## 0.9.13+17 — 28 Sep 2026

**What is on the lorry.** More grew an Inventory screen: the register of
self-owned lorries, the check taken standing at one, and the handover when it
changes driver. `GET /inventory/vehicles`, `/dashboard`, `/audits`,
`/handovers` and `/audits/prefill/:truck_id`, all gated on `inventory`, which
was already in the resource list and had nothing reading it.

**The count and the condition have to agree.** The server's roll-up reads
`condition` and never looks at a quantity — `computeCompliance` counts how many
items carry each condition and stops there. So an item recorded as four
expected, one found, condition Good produces a shortage of three *and a green
lorry*: a completed check that files the fleet as fine while recording the
opposite. Lowering a count now moves the line to Missing on its own, a
judgement made by hand survives a recount, and a short line left on Good stops
the save with the lines named. A draft is exempt — a count somebody walked away
from halfway should be savable as it stands.

**The checks queue.** This is the first feature whose whole point is being used
with no signal, so checks, handovers and signatures all go through the outbox.
One thing is unlike the rest of the app: `/api/inventory/*` mounts no
idempotency middleware, so the `X-Idempotency-Key` every queued write carries
is read by nobody there. A dead zone is still safe — the outbox returns a row
to pending without retrying when nothing reached the server — but a request
that landed and lost its response replays and writes a second check. Queued
anyway: losing a count taken in a yard is worse than a duplicate that is
visible on the list and removable. **BE-16** is the ticket to mount the
middleware that already exists.

**The handover has two signatures, and the screen names both.** `acknowledge`
branches on `role === 'outgoing'` and treats *everything else* as the incoming
driver, so an omitted role is not a validation error — it signs for the driver
taking the lorry and closes the record. There is no neutral "sign" button here
for that reason.

**Two figures reported as the server means them.** The vehicle register is
self-owned lorries only, because `listVehicles` filters `ownership: 'Self'` and
every dashboard KPI is scoped the same way — said on the screen rather than
left to look like data loss. And `compliance_pct` divides compliant lorries by
the *whole* fleet, so ten lorries with two audited and both green reads 20%;
the headline is the coverage it actually describes, and the percentage appears
only once half the fleet has been checked.

Checklists are read, not written. A twenty-item checklist typed on a phone in a
yard is a worse version of a job already done at a desk, so the app assigns one
to a lorry and leaves the authoring on the web.

478 tests to 501.

## 0.9.12+16 — 14 Sep 2026

**Inviting, and taking access away.** The Team screen can now add somebody,
change what role they hold, and revoke their access — `POST /users/invite`,
`PATCH /users/:id/role` and `DELETE /users/:id/access`.

Each control is gated on its own grant, because the grants are separate. The
seeded manager and operations_manager hold `users` read, create and update and
**not** delete: they can invite a person and change their role, and cannot take
their access away. Inviting also needs `roles:read`, since the form cannot name
a role without reading the list.

`GET /roles` does not answer a list. It answers `{ system, custom }` — the
seeded roles plus any this tenant wrote for itself, with the system version
filtered out where a tenant has overridden one. Reading it as a list gives an
empty picker, which looks like a company with no roles rather than a decode
that missed.

The server's rules are mirrored in the form so a mistake is caught before the
round trip: phone and email are both required — the temporary password is
emailed, so that field is not optional contact detail — and `owner` is left out
of both pickers rather than offered and refused.

Choosing Driver or Supplier asks which record the person *is*, from the
contacts the app already holds. That is not a nicety: `models/User.js` refuses
to save either membership without a `linked_entity_id`, and it throws after the
invitation row has been written, so leaving it out produces a half-made
invitation and an opaque error.

Nobody can change their own role or revoke their own access from here. The
server allows it, and an owner who does it locks themselves out of their own
company.

These three writes go straight to the server rather than through the outbox.
Every other queued write in this app is something that already happened — the
fuel was bought, the payment was taken — so recording it late is honest. An
invitation is not: it happens when it reaches the server, and queuing it would
tell an owner somebody has access when nobody has been emailed.

**Correcting 0.9.10+14.** That entry said the list shows whether somebody has
accepted their invitation. It cannot. `inviteUser` writes the membership as
`active` immediately, so an unaccepted invite is indistinguishable from a
member in that payload. The status the list does report is a revoked one, which
shows as "No access".

470 tests to 478.

## 0.9.11+15 — 14 Sep 2026

**The weight comes back.** The create form has sent `guaranteed_weight` since
0.9.8 and nothing ever read it, so a trip booked on a phone showed its weight
nowhere. It now sits on the trip's Details card, between the dates and the
lorry.

The field was on the wire the whole time. `listTripsEnriched` ends in an
`$addFields` stage with no `$project`, so the trip document is returned whole
— which also means the original backend ticket for this, asking the server to
start sending it, had nothing to do.

Shown as the fleet typed it. It is a String on the server too: "25 MT" and
"25" are both ordinary, and parsing either into a number would have the app
inventing a unit nobody entered.

467 tests to 470.

## 0.9.10+14 — 14 Sep 2026

**Who is in this company.** More grew a Team list: everyone with access to
this tenant, the role each holds, and whether they have actually accepted the
invitation yet. Read from `GET /api/users`, gated on `users:read`, which
manager and operations_manager hold along with owner and admin.

Outside parties sort last and are counted separately — "14 with access · 2
from outside the company". A supplier or a driver with a login is a different
kind of row from a colleague, and burying them in the middle of the staff list
is how one gets left behind after a job ends. The test is the membership's
`linked_entity_id`, which is the backend's own definition: it refuses to save
either membership without one.

An invited member says so. They have no name on their user record until they
accept, so the row falls back to the number they were invited on rather than
rendering an empty line — and an owner who has just invited somebody and sees
them listed would otherwise assume they can log in.

Role ids are spaced and capitalised, never renamed: `operations_manager`
becomes "Operations manager" and nothing becomes "Ops". The name here has to
match what whoever assigned it saw on the web.

That list endpoint sends the role under `role`, while `/auth/me` sends
`role_name` for the same concept — `listTenantMembers` projects it on the way
past. Both keys are read, or every row lands under "No role".

Read-only for now. Inviting, changing a role and revoking access all exist on
the backend and on the web; this screen answers the question those actions are
usually taken to answer.

458 tests to 467.

## 0.9.9+13 — 14 Sep 2026

**Seven roles, not one.** The backend seeds owner, admin, manager,
operations_manager, accountant, driver and supplier, and the app had been
written as though everyone were the owner. Two of those seven were being shown
money that is not theirs.

A supplier is an outside party — we hire its lorry and we pay it — and holds
`invoices:read` so it can see the bills it raises on us. The gate for "may this
role see what a trip is worth" was `invoices` alone, so a supplier opening a
trip was shown the freight we billed our customer and the rolled-up P&L of
every trip it carried: our margin on that same supplier, in the supplier's own
app.

The rule is now both sides of the ledger. What a trip is worth is what it
billed less what it cost, so a role holding one side only is not being shown
the economics — it is being shown its own paperwork. A driver holds
`expenses:read` to record diesel; that is not a claim on what the load was
booked at. Every role that should see money — owner, admin, manager,
operations_manager, accountant — holds both.

The Money tab was gated on `expenses`, which is why a driver had one at all. It
opens on the company's cash position, so it takes the same pair.

**A permission map cannot say "outsider".** `can(resource, action)` is
fleet-wide by construction, and roles are tenant-defined: nothing stops a
customer writing one that hands a supplier both halves, which on the map reads
exactly like an accountant. The signal was already on the wire and read by
nothing — a membership's `linked_entity_id`, which the backend refuses to save
a driver or supplier without. Gates now read a `SessionAccess`: the map, plus
whether this session belongs to someone outside the company.

**A hidden tab is not a closed branch.** Every gate up to here hid a control,
and none of them closed the route behind it. `/money` still resolved for a
driver who followed a link. Branch routes are redirected to the first tab the
role can open; the fifteen drill-downs pushed over the shell say so in place
instead, because a redirect from a link somebody sent you looks like the app
losing its place.

That same question — is the branch I am standing in still open to me — fixes a
live bug. `switchTenant` swaps the whole permission map and the switcher pops
its sheet, so an owner in one company who switched into a company where they
drive was left standing on a Home they could no longer read, with no tab
selected.

Contacts is four lists behind one screen and was gated on `parties` alone, so a
role that could read customers was handed suppliers, drivers and the lorry list
with it. Each chip now carries its own resource. Logging a challan as paid
books a truck expense in the same transaction, so it asks `expenses:create`
rather than anything about challans.

A queued write that dies on a permission now says it is finished rather than
carrying the server's "your role doesn't allow that", which reads like
something to retry. A driver queues an expense in a yard with no signal and the
owner narrows the role before it drains; that is ordinary, not a bug.

**Not fixed by this.** The server still sends every figure. There is no entity
scoping anywhere in the backend — `req.tenant_scope` is the tenant and nothing
reads `linked_entity_id` — so a driver or supplier session still receives every
trip in the company with its freight and P&L, and these gates are the app
declining to draw them. `GET /money-overview` carries no authorisation at all.
Until BE-14, BE-15 and BE-20 are live, neither role should be issued to a real
outside party.

412 tests to 458.

## 0.9.8+12 — 6 Sep 2026

**The rest of the web form, folded away.** E-Way Bill number, EWB validity
date, guaranteed weight and notes now live behind a collapsed "More
details" on step 3. It says whether anything is inside — "optional" when
empty, "2 filled in" when not.

Folded by default on purpose. The three-step form exists because the web's
single long page is the wrong shape for a phone at a loading point, and
putting an E-Way Bill number between an owner and a booked trip would undo
that. None of the four gate a booking.

Guaranteed weight stays free text, because the field is a String on the
model: a fleet writes "25 MT" as readily as "25", and refusing the first
would be the app inventing a rule the server does not have.

The E-Way Bill number is twelve digits or nothing. The server validates
none of it, so that rule is the app's — the same one the web applies as you
type. A half-typed number blocks submission with a reason rather than going
over as junk.

Unset fields are absent from the body rather than null. The server writes
`|| null` for each, so an omitted key lands identically and the body stays
readable in a log.

403 tests to 412.

## 0.9.7+11 — 6 Sep 2026

**The app refreshes itself.** It had been fetching once per launch and then
going quiet: every controller loads from `build()`, which runs once, and a
controller inside the tab shell is never rebuilt — `indexedStack` keeps all
four branches alive, so switching to Trips did not re-run it. On resume the
app drained the outbox and nothing else, pushing what the device owed the
server without ever pulling what the server had. A trip advanced on the web
stayed invisible until somebody pulled down.

The cache TTLs were written for exactly this and had never been consulted
after the first load. They are now.

Two kinds of signal, because they deserve different answers. Coming back to
the foreground *might* mean new state — the phone may have been in a pocket
for six hours or six seconds, and refetching after six seconds wastes a
fleet owner's data, so it is gated on each feature's TTL. A queued write
reaching the server is not a guess: this app changed that state, so every
TTL is wrong and everything refreshes regardless of age.

Refreshes are always in the background. What is on screen stays there while
the request runs — a spinner over good data because someone unlocked their
phone is worse than data a few seconds old.

Wired into all seven feature controllers: trips, home, money, challans,
compliance, documents and contacts.

The outbox asks the database whether a row actually reached `done` rather
than assuming a finished send succeeded — rows that fail permanently also
leave the queue, and that is the difference between having sent something
and having tried.

391 tests to 403.

## 0.9.6+10 — 6 Sep 2026

**The From/To list is the web app's list.** `indianRoutes.js` ported city
for city — 36 states and union territories, 1,126 cities, up from the 250
this app had been carrying.

The list was the smaller half of the problem. `RouteSelect` on the web
writes `${city}, ${state}` into `route.origin`; the app wrote a bare
"Nagpur". Both clients write free text into the same field, so one journey
was becoming two routes in any report that groups by them — and quietly
worsening with every trip booked on a phone. The app now stores
"Nagpur, Maharashtra", exactly what the web stores.

Search matches state names too, as the web's does, so typing "Kerala"
offers Kerala's cities. Suggestions show the city in normal ink with the
state quieter beside it: two lorries a state apart can share a town name,
and the state is what tells them apart. Ranking still puts a prefix match
above a substring one, which the web does not do — that decides which
suggestion is easiest to reach, never what gets stored.

A test pins the port: 36 states, 1,126 cities, and the flattened list
agreeing with the grouped one. A partial copy is now a failing test rather
than a route the app cannot offer.

**Not fixed by this:** trips already created on the phone still hold bare
city names. Reconciling those means a backfill against the same list,
server-side.

380 tests to 391.

## 0.9.5+9 — 6 Sep 2026

**Freight can be priced as a rate.** Step 3 of a new trip opens with the
eight bases the model accepts — Fixed, per tonne, per kg, per trip, per
day, per hour, per litre, per bag. Fixed behaves as before; everything else
asks how many and the rate per one, then shows the total with its
arithmetic beside it: `12.5 tonnes × ₹1,840 = ₹23,000`.

The computed figure is shown rather than typed. The point of a rate is that
the total follows from it, and a freight amount an owner could edit away
from units × rate is one they cannot defend to the customer.

Quantities are held as integer thousandths, for the same reason money is
held as paise: freight is units × rate, so a binary float on either side
puts a rounding error straight into a rupee figure. The product rounds to
the nearest paisa rather than truncating.

The body now carries `billing_type`, and `units` and `rate` where they
apply. That matters past this screen — the server recomputes `amount` only
when it is missing, so sending the basis alongside the figure is what makes
an invoice explicable months later. Nothing was broken before: the model
requires `billing_type` on an active trip, but the service defaults it to
Fixed, which is what the app had been relying on without saying so.

**A disabled Create button now says why.** "Enter how many tonnes", "Enter
the FM number", "Check the LR number". A disabled button with no
explanation is indistinguishable from a broken one, which is how it tends
to get reported.

364 tests to 380.

## 0.9.4+8 — 6 Sep 2026

**Home leads with the four sections that had no tab.** Challans, Compliance,
Documents and Contacts were reachable only by opening More and reading a
list. They are now a row of targets at the top of Home, each carrying a
count when it has something to answer for — so the row doubles as the "is
anything about to break" glance rather than being four inert shortcuts. The
counts come from caches the app already holds, so the row costs no request
and fills in offline.

With the tiles carrying the numbers, the two Compliance and Challans rows
added in 0.9.2 collapse to a single alert that appears only when something
is actually wrong, and carries the sentence a badge cannot — which lorry,
which paper, how long ago. Compliance outranks challans there: an expired
paper stops the lorry at a checkpoint today, and a fine is money, which
waits.

**Documents behaves like Drive.** Every file row has a ⋮ menu — Open,
Share, Rename, Delete — so a paper can be acted on without opening it
first. Clearing out expired certificates no longer means opening each one.
Those four actions used to be private to the detail screen, which is why
nothing else could offer them; they now live in one place that both screens
use, with the same permission gating throughout.

Section headers count what is under them, a folder row ends in a chevron
while a file row ends in ⋮ — they make different promises — and grid tiles
show real thumbnails for images the phone already has. Not for every image:
this backend has no thumbnail endpoint, so drawing a grid would mean
downloading a screenful of documents, which on a lorry is somebody's data
plan. The library gets more visual the more of it you have actually used.

**Two rendering faults fixed.**

`FM/2026/0042` printed as "FM FM/2026/0042" on the card, because 0.9.3
prefixed the label unconditionally and tenants commonly number their memos
with it already. The prefix is now added only when the number does not
carry one, decided in a single place so the card, the title and anything
added later cannot disagree.

The route line put From and To in two Flexibles either side of the arrow.
Equal flex caps each at exactly half the row, so "Visakhapatnam → Pune" cut
the origin while half the destination's space sat empty. It is one text
span now: the width is shared, each end takes what it needs, and the
ellipsis appears only when the route genuinely does not fit. Three widget
tests pin it — no decode test sees rendered width.

357 tests to 364.

## 0.9.3+7 — 6 Sep 2026

Two features the backend had been serving all along and the app never read.

**The driver fills in from the lorry.** `Truck.current_driver_id` has been
in the `/trips/availability` payload since that endpoint existed. Choosing
a lorry now offers its usual driver, resolved from the same response — that
call returns trucks and drivers together, so this costs no extra request.

It says out loud that it is a guess: *"Usually drives MH 12 AB 1234. Change
it if someone else is."* `current_driver_id` is who normally drives the
lorry, not who is driving it today, and someone else being behind the wheel
is exactly the case nobody thinks to check. Choosing a driver by hand
clears the note, and only a driver the availability call actually returned
is ever offered — one who has left the fleet is still on the truck record,
and filling them in would be a 400 on submit.

**Trip status carries its date and time.** `Trip.milestone_dates` records
every transition, and the app had been ignoring it. Each rung the trip has
reached now shows the day beneath its pip, and the current status is spelled
out under the strip: "In-Transit since 24 Aug, 04:08 pm" — the question a
timeline always raises and rarely answers.

A rung is dated from the *last* time it was reached rather than the first,
because a trip reverted and re-advanced carries two entries and the later
one is where it actually is. Entries with an unusable timestamp are dropped
rather than drawn as "changed on —".

343 tests to 357.

## 0.9.2+6 — 6 Sep 2026

**The navigation bar stays at four.** 0.9.1 gave Compliance a fifth tab,
which crowded every label to roughly 60dp on a 360dp phone and pushed the
longest one into an ellipsis at large font scales. Compliance and Challans
are now cards on Home instead, and they are better there than a tab could
ever be: a tab can only say "Compliance", while a card has room to say
which lorry, which paper, and how long you have.

Both read the fleet payload the app already caches, so neither costs a
request and both work with no signal. Both are gated on `trucks:read`, the
permission the backend actually enforces on the challan lookup.

The challan card says "No lorry has been checked yet" rather than "nothing
outstanding" when the provider lookup has never run, and names the lorries
that cannot be checked at all when some are missing a chassis number —
"no challans" is not a claim to make on a lookup nobody has performed.

Reverting the tab also undid the three things that only made sense while
Compliance lived inside the shell: its drill-downs left the branch,
navigation went back to `push`, and the four compliance screens dropped the
extra bottom padding that existed to clear the docked FAB. Outside the
shell there is no FAB, and that padding was 64dp of dead space under every
list.

## 0.9.1+5 — 5 Sep 2026

Seventeen items from a customer feedback list. Two of them were features
that had never been wired up at all, which is why they were reported as
bugs rather than as gaps.

**Three dead tap targets.** A trip's Docs tab listed its papers as plain
rows with no tap handler, so the only way to open a trip's paperwork was to
leave the trip and find it again in the library. Home's Fleet and Active
Trips cards were the same. All three navigate now.

**Compliance had no route from Home on a healthy fleet.** The alert card
vanished entirely when nothing was expired or expiring, which left the
section reachable only through More. It now shows a neutral card instead of
nothing — red and amber still mean what they meant. Compliance also gains
its own tab, gated on `trucks:read` rather than `compliance:read`, because
`GET /api/trucks` is the endpoint those screens actually call.

**Documents is a folder browser.** Folders per owner, each carrying the
expiry state of what is inside so a folder with an expired paper says so
before it is opened. Search goes flat, the way Drive does, and covers file
name, doc type and owner id — which for a lorry is the plate, so one box
answers both "by lorry number" and "by file name". Plates match however
they are spaced. Grid or list, and sorting by urgency, date or name.

**Documents can be previewed and actually shared.** Images render in the
app with tap-to-zoom; the gate reads the *detected* file type rather than
the claimed one and refuses when they disagree, because a PDF uploaded as
`image/jpeg` reaching an image decoder is a grey box with no explanation.
PDFs keep a placeholder — no PDF engine is bundled.

Sharing previously did not share: it fetched a signed link and put it on
the clipboard, so nothing ever reached WhatsApp. It is now three actions,
which is what the server's two signing windows were always for — send the
file itself, share a 24-hour link, or copy a 10-minute one.

**Freight memo numbers.** `fm_no` was posted by the create form and never
read back. Trip cards, the detail title and the create confirmation now
show it, falling back to the trip number. The `FM` prefix appears only when
the server sent one; labelling a fallback "FM" would be a claim about a
document that does not exist.

**From/To suggest cities** from a bundled list of freight destinations.
Suggestions, never a closed set — plenty of freight moves to a mandi or a
plant gate that will never be on any list.

**Challans sort** by amount, age or plate, with separate defaults per tab.
"Oldest" reaches into the individual challans rather than the lorry total,
because the lorry that owes the most is rarely the one with the oldest
fine.

181 tests at 0.5.2, 298 at 0.9.0, 343 now.

## 0.9.0+4 — 28 Aug 2026 — customer preview

**Crash reporting, after all.** Phase 0 recorded F0-17 as removed because
Sentry's Android SDK pins a Kotlin language version this project's AGP will
not compile. Reports go to the app's own backend instead. That is a smaller
pipeline than a hosted service, but it always builds, the data never leaves
the customer's infrastructure, and reading it needs no third-party account.

A report is written locally before it is sent, and lives in its own table
rather than the outbox. Writing first is what gets a fatal crash out at all
— the report that killed the process is still there when the app next
opens. The separate table is what stops a crash loop filling the outbox and
stalling real work. Schema v3, additive, so an in-place upgrade keeps its
cache and its queue.

**The tenant switcher** (F0-10), the last Phase 0 gap. It appears only for
someone who belongs to more than one company, and says up front that
switching clears the cached data for the company being left.

Eight unused dependencies removed, and `dart format` across `lib/`.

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
Both were closed in 0.9.0+4.
