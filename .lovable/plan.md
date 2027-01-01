# Rent and Radiate — staged implementation plan

## Scope and release safety

Improve the existing app, not rebuild it. Preserve branding, all accounts and records, current roles, Google/phone sign-in, Razorpay, current checkout pricing, existing customer QR display, and management of active rentals. No live financial or rental-control changes before isolated testing. The current main preview and published app share a Lovable Cloud database; preview alone is not a database safety boundary.

Use an implementation draft with a separate test database. Confirm isolation from the draft creation result; if it falls back to the live database, stop all database writes and report the blocker. Use clearly identified test fixtures only in the isolated environment, never insert demonstration records into production. Do not accept the draft or publish during implementation.

Before any live acceptance, the owner must confirm the newest backup timestamp from More → Database → Manage → Backups. The backup inventory cannot be verified by the available tools. Daily database snapshots do not include storage files. A rollback of code does not undo financial transactions or restore database rows.

## Confirmed reuse and gaps

- React/Vite application, existing route tree, authentication provider, and protected user_roles support the four required roles. Keep them intact.
- platform_settings, its admin editor, and get_public_platform_settings already provide centralized pricing controls. The inspected schema has no global rental-service toggle. rental_platform_fee_enabled controls fees, not rental availability.
- return_requests and return_status_history already exist. One return request currently exists. There is already a UNIQUE rental_id constraint; there are no foreign keys on these two return tables in the inspected constraint results.
- DeliveryTracking contains customer return submission, progress, photos, and shop actions; Vendor has a separate returns list, and AdminDeliveryPanel reads returns. Extend these rather than creating a duplicate return subsystem.
- The existing return statuses cover requested → approved → pickup_scheduled → picked_up → returned_to_store → refund_processed → completed, plus rejected. The return triggers log changes and mark the original order returned; they do not implement the requested wallet workflow. The inspected return UPDATE policy covers customer, shop, and admin rather than restricting each operation by actor and transition.
- No wallet tables were found. Checkout's “Wallets” option means external Razorpay-supported wallets, not an internal Rent and Radiate balance. Rewards are a separate concept and must not be relabeled as money.
- Existing rental deposit refunds are separate from purchased-product refunds: tg_auto_create_refund_on_return skips purchases. Keep rental deposit processing intact and prevent purchase wallet credits from invoking it.
- Delivery assignments, partner approval/online status, existing OTP functions, customer QR generation, map coordinates, distance helpers, and Google Maps directions can be reused. verify-rental-qr currently looks up an order token and permits shop/admin/customer callers; it neither authorizes assigned partners nor consumes a delivery verification token.
- Existing OTP code expects Twilio configuration. The secret-name inventory contains Razorpay credentials but no Twilio API key or sender number. Do not describe SMS as operational.
- useSupportContact and support_contact exist, but the live support row is support@bloom.example; Contact hardcodes another email and the fallback is also outdated. Updating only one would leave inconsistent support contact details.

## Stage 1 — rental control and support contact

Add a default-OFF persistent rental toggle plus change metadata in the existing settings system. Only admins may change it; record audited changes. Preserve all existing rental records, including unpaid existing bookings, while blocking new booking/payment initiation according to the brief. Allow the management and completion of already active rentals. Confirm treatment of extending existing rentals against the owner's preservation rule before disabling extension paths.

Enforce new rental restrictions in order creation and relevant product writes, not just buttons. Inspect automatic product pricing triggers so normal purchase-product edits remain possible while rental pricing is locked. Handle “both” products without disabling their purchase flow. Cover ProductDetail, Cart, Checkout, vendor listing/editing, discovery actions, and agent/API paths. Fail safely if settings cannot load and keep normal purchases available.

Add Rental Management → Global Rental Control to the existing admin interface with status, last-updated time, and administrator. Reuse existing components and styling. Centralize the supplied support email, update customer support surfaces and relevant email templates, and update the support_contact row only in the isolated environment first. Do not change unrelated privacy, partnership, or sender identities without confirming their purpose.

Acceptance: OFF rejects direct new-rental API attempts and vendor rental edits; existing rental management and normal purchases remain available; ON restores new rentals; non-admin changes fail; support links display the supplied address.

## Stage 2 — return policy and secure return lifecycle

Confirmed policy: delivered purchases may be returned within seven days after delivery, unused only, with all accessories; no category exclusions unless specified by the owner. Both fixed and percentage return fees are selected. Confirm the eligible amount, fixed rupee fee, and percentage rate before enabling new purchase-return credit/charging paths. Do not invent those financial rules.

Extend existing return rows additively with financial snapshots, inspection fields, and assignment/verification references. Preserve old statuses and records; map existing statuses to the new display labels where practical and add only genuinely missing states. Add explicit backend transitions and operation-specific authorization. Customer request creation derives customer, shop, original order, and eligibility server-side. Existing order-level uniqueness is sufficient while orders represent one product; inspect actual quantity/item semantics before adding per-item returns.

Provide separate customer, shop, delivery, and administrator return views with search and progress. Require rejection reasons; use private proof storage and valid order-based upload paths. Shop verification records received quantity, accessories, condition, evidence, and notes. Disputes halt credit and require an audited administrator decision.

Acceptance: correct shop sees each request; other customers/shops cannot read it; unauthorized or skipped transitions fail; disputes never auto-credit; retries do not duplicate requests or notifications.

## Stage 3 — return pickup, navigation, and independent verification

Use an atomic, server-authorized return task claim that requires approved/online eligibility and prevents two partners winning. Existing delivery_assignments are order-based and allow multiple partner offers; decide whether an additive return reference is sufficient without conflicting with active outbound assignments. Separate return tasks in the partner dashboard.

Before acceptance expose only the minimal area/location details needed for distance and task choice; do not expose customer names or phone numbers. After assignment show full necessary pickup/drop information and directions. Label straight-line distance as approximate, not road travel time. Do not introduce continuous GPS tracking unless separately enabled with explicit consent and an active-task authorization design.

Preserve customer QR generation. Add an order/task-bound, short-lived verification challenge for partner scanning rather than treating the legacy order token as reusable proof. Verify OTP or QR through the same atomic completion operation; neither method depends on success of the other. Handle camera denial, manual token entry, expiry, reuse, incorrect attempts, offline retries, and SMS failure honestly. Do not send real SMS from test fixtures.

Acceptance: concurrent claims produce one assignee; unrelated partners cannot inspect tasks; customer pickup requires verification; partners cannot verify product condition; expired/reused/wrong-task QR and OTP fail; both methods converge without duplicate confirmation.

## Stage 4 — wallet ledger and return fees

Create an internal wallet account and append-only financial ledger, separate from rewards and external wallets. Store integer paise. Backend transactions lock the account/return, derive amounts from settled eligible order values, cap deductions to the eligible amount, and credit each verified return exactly once. Store the fee rule and its snapshot; later fee changes never silently change a submitted return quote.

Create admin-configurable combined fixed-and-percentage fee settings with activation and policy text; neither initial rate has been supplied. Add category rules only if the confirmed policy needs them. Do not charge any unapproved deduction. Show pending credit separately from spendable balance; expose customer-only wallet history and audited administrator transaction views. Manual adjustments use one explicit audited operation, not direct balance edits.

Acceptance: exact paise calculation, capped fees, no pending-credit spending, one credit after repeated verification, no negative balances, and correct concurrent debits. Cross-user reads and client balance/ledger writes fail.

## Stage 5 — internal wallet checkout and financial reconciliation

Add internal balance as a distinct payment source, preserving the existing external-wallet option. Reserve wallet funds atomically against the order with a unique reference and compute the remaining amount server-side. Do not change grand_total to hide the wallet contribution. Full-wallet orders finalize atomically; partial orders use Razorpay only for the remaining payable amount.

Inspect and adapt all relevant payment routes together: Razorpay creation/verification, manual UPI review, COD/store payment, receipts, settlements, refunds, and failure/cancellation handling. Match payment proof to the server-created amount and order. Release reservations on failed/cancelled flows safely; retries and concurrent gateway callbacks cannot double debit, credit, or finalize. A partial-payment return cannot refund more than the eligible settled value.

Acceptance: full/partial wallet purchases, preserved balance remainder, gateway failure and safe retry, duplicate callbacks, concurrent checkout, accurate receipts/settlements, and unchanged standard checkout without wallet usage. No real payment is considered tested without an authorized test transaction.

## Stage 6 — administration, regression, and release

Extend existing settings, returns, wallet, delivery, users, disputes, product/shop management, notification, and audit sections. Compute statistics through complete backend aggregates with correct authorization, not capped client lists. Reuse existing notification infrastructure; deduplicate by operation/event identity.

Run the brief's rental, return, wallet, verification, and four-role regression scenarios. Retain focused rule tests and exercise the relevant screens in the browser. Check build, runtime, permission, storage, concurrency, and transaction recovery errors after each stage. Verify all necessary configuration without exposing secret values.

Before acceptance: review tested additive migrations and recovery steps, confirm backup evidence, review external configuration and fixture exclusion, inspect all role paths, and obtain release approval. Apply the reviewed changes and publish only after the release gate is satisfied. The final implementation report must list features, changed files, migrations, functions, access-policy changes, external configuration, tests, limitations, and remaining release steps.

## Open decisions and release blockers

- Owner confirmation: the fixed rupee amount and percentage rate for the combined return fee, plus the eligible amount basis. Return eligibility is confirmed as seven days, unused only, with all accessories.
- Owner evidence: newest recoverable backup timestamp before any live risky changes.
- External setup: supported SMS provider credentials and sender configuration; end-to-end SMS testing remains blocked without them.
- The implementation draft has been created. The drafts list confirms its own isolated test database; changes there do not reach the live app. Main preview is not isolated.

## Current delivery status

Dependency inspection and this plan are complete. No application source, live database rows, permissions, payment settings, or external integrations were changed by this audit. Implementation and runtime acceptance tests are not complete. Stage 1 has been dispatched to the separate implementation draft and is running; completion and test results have not yet been reported. Implement the confirmed seven-day return eligibility rule in the later return stage; hold financial activation until the owner supplies both fee rates.
