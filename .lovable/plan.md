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

Confirmed policy: delivered purchases may be returned within seven days after delivery, unused only, with all accessories; no category exclusions unless specified by the owner. Confirmed return fee: recalculate the existing platform-fee slabs on the eligible returned-item amount, then add 5% of that amount. Do not substitute the original checkout fee. Confirm the eligible refund amount from the settled returned product quantity before activation and cap the total deduction at that amount. Do not invent those financial rules.

Extend existing return rows additively with financial snapshots, inspection fields, and assignment/verification references. Preserve old statuses and records; map existing statuses to the new display labels where practical and add only genuinely missing states. Add explicit backend transitions and operation-specific authorization. Customer request creation derives customer, shop, original order, and eligibility server-side. The current schema and Cart insert each product line as a rentals row with product_id and quantity. Add quantity-aware partial returns without rebuilding orders or dropping the existing one-request-per-order uniqueness constraint: track requested/verified quantities and the remaining non-returned quantity. If a future grouped multi-product order is introduced, attach item references additively rather than assuming such a structure already exists.

Provide separate customer, shop, delivery, and administrator return views with search and progress. Require rejection reasons; use private proof storage and valid order-based upload paths. Shop verification records received quantity, accessories, condition, evidence, and notes. Disputes halt credit and require an audited administrator decision.

Acceptance: correct shop sees each request; other customers/shops cannot read it; unauthorized or skipped transitions fail; disputes never auto-credit; retries do not duplicate requests or notifications.

## Stage 3 — return pickup, navigation, and independent verification

Use an atomic, server-authorized return task claim that requires approved/online eligibility and prevents two partners winning. Existing delivery_assignments are order-based and allow multiple partner offers; decide whether an additive return reference is sufficient without conflicting with active outbound assignments. Separate return tasks in the partner dashboard.

Before acceptance expose only the minimal area/location details needed for distance and task choice; do not expose customer names or phone numbers. After assignment show full necessary pickup/drop information and directions. Label straight-line distance as approximate, not road travel time. Do not introduce continuous GPS tracking unless separately enabled with explicit consent and an active-task authorization design.

Preserve customer QR generation. Add an order/task-bound, short-lived verification challenge for partner scanning rather than treating the legacy order token as reusable proof. Verify OTP or QR through the same atomic completion operation; neither method depends on success of the other. Handle camera denial, manual token entry, expiry, reuse, incorrect attempts, offline retries, and SMS failure honestly. Do not send real SMS from test fixtures.

Acceptance: concurrent claims produce one assignee; unrelated partners cannot inspect tasks; customer pickup requires verification; partners cannot verify product condition; expired/reused/wrong-task QR and OTP fail; both methods converge without duplicate confirmation.

## Stage 4 — wallet ledger and return fees

Create an internal wallet account and append-only financial ledger, separate from rewards and external wallets. Store integer paise. Backend transactions lock the account/return, derive amounts from settled eligible order values, cap deductions to the eligible amount, and credit each verified return exactly once. Wallet credit is the normal method, not an unconditional legal restriction: an applicable legally required refund method must take precedence; hold financial activation until the disclosed refund terms and exception path are reviewed. Store the fee rule and its snapshot; later fee changes never silently change a submitted return quote.

Create admin-configurable combined platform-fee-and-percentage settings with activation and policy text. The percentage is 5%; the platform-fee component must be recalculated from existing slabs using the eligible returned-item amount. Do not silently charge again a fee already retained or excluded from the eligible refund amount; show all inclusions/deductions separately. Add category rules only if the confirmed policy needs them. Do not charge any unapproved deduction. Show pending credit separately from spendable balance; expose customer-only wallet history and audited administrator transaction views. Manual adjustments use one explicit audited operation, not direct balance edits.

Acceptance: exact paise calculation, capped fees, no pending-credit spending, one credit after repeated verification, no negative balances, and correct concurrent debits. Cross-user reads and client balance/ledger writes fail.

## Stage 5 — internal wallet checkout and financial reconciliation

Add internal balance as a distinct payment source, preserving the existing external-wallet option. Reserve wallet funds atomically against the order with a unique reference and compute the remaining amount server-side. Do not change grand_total to hide the wallet contribution. Full-wallet orders finalize atomically; partial orders use Razorpay only for the remaining payable amount.

Inspect and adapt all relevant payment routes together: Razorpay creation/verification, manual UPI review, COD/store payment, receipts, settlements, refunds, and failure/cancellation handling. Match payment proof to the server-created amount and order. Release reservations on failed/cancelled flows safely; retries and concurrent gateway callbacks cannot double debit, credit, or finalize. A partial-payment return cannot refund more than the eligible settled value.

Acceptance: full/partial wallet purchases, preserved balance remainder, gateway failure and safe retry, duplicate callbacks, concurrent checkout, accurate receipts/settlements, and unchanged standard checkout without wallet usage. No real payment is considered tested without an authorized test transaction.

## Stage 6 — administration, regression, and release

Extend existing settings, returns, wallet, delivery, users, disputes, product/shop management, notification, and audit sections. Compute statistics through complete backend aggregates with correct authorization, not capped client lists. Reuse existing notification infrastructure; deduplicate by operation/event identity.

Run the brief's rental, return, wallet, verification, and four-role regression scenarios. Retain focused rule tests and exercise the relevant screens in the browser. Check build, runtime, permission, storage, concurrency, and transaction recovery errors after each stage. Verify all necessary configuration without exposing secret values.

Before acceptance: review tested additive migrations and recovery steps, confirm backup evidence, review external configuration and fixture exclusion, inspect all role paths, and obtain release approval. Apply the reviewed changes and publish only after the release gate is satisfied. The final implementation report must list features, changed files, migrations, functions, access-policy changes, external configuration, tests, limitations, and remaining release steps. Include Part 17’s six end-to-end simulations with distinct customer, shop, partner, and administrator test accounts.

## Open decisions and release blockers

- Confirmed financial setting: existing platform-fee slabs recalculated on the eligible returned-item amount plus 5%. Review the eligible settled-product refund base, partial-quantity allocation, and policy/legal exceptions before activation. Return eligibility is confirmed as seven days, unused only, with all accessories.
- Owner evidence: newest recoverable backup timestamp before any live risky changes.
- External setup: supported SMS provider credentials and sender configuration; end-to-end SMS testing remains blocked without them.
- The implementation draft has been created. The drafts list confirms its own isolated test database; changes there do not reach the live app. Main preview is not isolated.

## Current delivery status

Dependency inspection and this plan are complete. No application source, live database rows, permissions, payment settings, or external integrations were changed by this audit. Implementation and runtime acceptance tests are not complete. Stage 1 has been dispatched to the separate implementation draft and is running; completion and test results have not yet been reported. Implement the confirmed seven-day return eligibility rule in the later return stage; implement the confirmed slab-plus-5% calculation with financial activation gated by isolated tests, refund-policy review, and release approval.


## Part 17 — additional business safeguards

### Scope and handoff

The owner confirmed these additions belong in the existing draft “Rental, Returns & Wallet — Staged Implementation,” not the live/main app. Its most recently read status is working with its own isolated test database. This chat has recorded the addendum and amended the plan; it has not modified the draft's implementation. A running draft does not receive later uploads or instructions from its parent chat. Open that draft in the drafts panel and submit the Part 17 upload plus this consolidated plan there before its next implementation stage. Do not create another competing implementation or accept/publish the draft as part of this handoff.

### Extend Stage 2: eligibility, condition, and customer protection

- Support validated category-specific windows, with the confirmed seven-day default and unused/all-accessories rule unless an explicit category override is configured. Store the applicable policy snapshot and show conditions before purchase, plus the last eligible return date on delivered orders. Determine deadlines from the actual delivery timestamp; define the timezone and deadline semantics explicitly before tests, not from order-creation time.
- Distinguish unused, used, damaged, missing accessories, and incorrect product received. The default voluntary return condition does not silently decide defect/incorrect-item or legally required exceptions; provide a separately auditable dispute/refund-policy path for those cases.
- Handle partial quantities against actual line-level orders; derive eligible credit for the verified quantity, prevent cumulative returned quantity exceeding the purchased quantity, and prevent repeat financial credit for the same units. Never mark the entire original sale returned when only some units were verified.
- Record return history and review suspicious patterns using the existing fraud/admin surfaces where appropriate. Flag for review rather than ban solely on frequency. Do not invent punitive thresholds, hidden fees, or unconfirmed category exclusions.

### Extend Stages 2–3: inventory, proof, and failed tasks

- Treat return receipt as an inspection hold, not an automatic stock increment. Only the owning shop can release suitable verified quantity for resale; damaged/unsuitable units remain unavailable. Condition decisions and stock movements have linked reasons and references.
- Inspect and extend the current stock model with atomic reservations. Lock relevant stock/date-range allocation and ensure purchase units and overlapping rentals cannot overbook capacity; release reservations idempotently on applicable cancellation. Do not introduce serialized physical-unit records unless the current inventory needs them.
- Preserve existing delivery_proofs and OTP/QR verification fields; add return task references only where necessary. Customer handover, partner pickup, shop delivery, and shop inspection are separate actor-authorized events. Photos must use private storage and relevant order/task access. Never treat a partner's photo or delivery confirmation as shop condition approval.
- Define reason-required cancellation/failed-pickup/failed-drop/reassignment operations for each actor and stage. Preserve the last valid state on failures. Post-acceptance cancellation costs, refunds, and partner compensation remain disabled until the owner approves those financial rules.
- Incomplete delivery does not generate automatic return credit or a wallet charge. Distinguish releasing an unspent reservation from a completed financial debit, and reconcile already-paid orders through an explicit permitted refund operation.
- Require approved/online/non-suspended eligibility at claim and assignment time; enforce simultaneous task capacity according to the current delivery model, not an arbitrary invented limit. Administrators can reassign unavailable partners with a reason and audit trail; prior partner access is removed and status/proof history is retained.
- Report completed/accepted/rejected/cancelled tasks, failures, delivery duration, and complaints from real events. Only claim approximate distance, not live tracking or road time, unless the respective service and permissions are actually available.

### Extend Stages 4–5: journal and settlement reconciliation

- Reuse payments, vendor_settlements, and existing financial records, with an append-only, uniquely referenced journal for new financial movements. Link customer payments, shop earnings, platform fees, return credits, wallet purchases, gateway outcomes, failures, and adjustments without rewriting historical records. Integer paise is the source of truth for new journal arithmetic; convert legacy numeric INR exactly at the boundary.
- The inspected settlement trigger creates a purchase settlement on delivered status and does not reconsider an existing settlement. Therefore add an explicit return hold/adjustment path: pending/processing settlements stop eligibility for the returned portion; paid settlements receive a visible reconciliation entry, never a silent overwrite or undocumented deduction. Partial returns retain the eligible non-returned sale portion.
- Verify payment state, signature, order identity, amount, and currency server-side. Handle repeat callbacks/webhooks and interrupted operations through the same idempotent transaction references; new webhook endpoints verify their sender and never expose private data. Do not add a new webhook endpoint merely to make a screen look complete.
- Reconcile wallet account balance with its posted ledger, show pending separately, and prevent spending/transfer/withdrawal of unauthorized or pending amounts. Add transaction status, reference, description, search/filter, and audited adjustment screens. No direct administrator balance-edit control.
- The addendum supersedes the earlier unconditional wallet-only instruction whenever an applicable legally required refund method exists. Do not certify legal compliance from the brief alone; require review of the disclosed wallet/refund policy and the exception mechanism before enabling those financial flows.

### Extend Stage 6: monitoring, performance, and audit

- Reuse existing admin_audit_log, security_events, fraud_alerts, and existing admin panels; do not duplicate them. Add operation references, actor, timestamp, and prior/new status in authorized audit events, with no passwords, tokens, OTPs, payment secrets, or unnecessary private details.
- Surface failed financial, notification, OTP, database, and assignment operations to administrators with redacted details and retry/resolution status. Inspect existing logging before adding any external monitoring integration or exporting data.
- Apply server-side filters, stable pagination, complete aggregates, relevant foreign-key/policy indexes, and appropriate caching. Review missing relationships and duplicate rows before any corrective migration; add/backfill compatible columns or links rather than destructive restructuring.
- Preserve existing OTP expiry/attempt safeguards. There is no standard backend-wide rate-limiting primitive; additional ad-hoc sensitive-API throttling requires owner confirmation of its extra maintenance/tradeoffs before implementation. This is a held enhancement, not a claim that the existing endpoints are protected by a universal limiter.
- Add test cases for quantity-level partial return and deadline boundaries, stock reservation contention, damaged-return hold, unavailable-partner reassignment, post-settlement return adjustment, pending wallet credit, repeated webhook calls, failed delivery without automatic wallet posting, unauthorized condition approval, and administrator-visible error recovery.

### Confirmed fee and remaining policy decisions

- Both return fee components are confirmed: existing slabs recalculated on the eligible returned-item amount plus 5%. The refund-base/partial-quantity allocation and legal exception handling still need financial-policy validation, not another fee-rate choice.
- Category overrides can be configured, but no initial override values have been supplied; preserve the approved default.
- Cancellation charges/refund/partner-compensation rules and the exact simultaneous-task capacity must be confirmed against business policy/current model before enabling corresponding financial/capacity changes.
- Required legal refund exceptions and disclosed wallet terms need review; no legal compliance conclusion is claimed.
- Backup evidence, actual SMS configuration, and completed draft regression results remain release prerequisites.

### Current Part 17 status

Requirements and integration plan recorded; no Part 17 app or live-database changes performed here. The implementation handoff to the existing draft still requires submitting this addendum in that draft's chat. No new end-to-end simulation or financial flow has been claimed tested.


### Confirmed return fee calculation

For an eligible returned-item amount A in integer paise, compute the existing platform-fee slab component on A, plus the 5% component using one documented paise-rounding rule, then cap the total fee at A. Display A, each fee component, total deduction, and final credit separately. No extra deductions without an approved policy. Store the applicable slab/version and quote on the return; do not change it after submission or charge it twice. The original checkout platform fee is not the source of the return's slab component. Tests must cover slab boundaries, tiny values/paise rounding, fee caps, partial quantities, repeated verification, and configuration changes after a quote. These are implementation acceptance requirements, not a claim that the calculation is deployed or tested.
