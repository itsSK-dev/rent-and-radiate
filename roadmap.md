# Current work

- [x] Inspect existing rental, return, delivery, verification, payment, role, support, and database dependencies; prepare the staged implementation plan.
- [x] Create the implementation draft and confirm its own isolated test database; untested changes stay away from the live database.
- [ ] Stage 1: rental control (default OFF) and centralized support contact — running in draft “Rental, Returns & Wallet — Staged Implementation”; await its tested result.
- [ ] Stages 2–5: secure purchased-item returns, pickup verification, return fees, wallet ledger, and wallet checkout. Seven-day, unused-with-all-accessories purchase-return eligibility is confirmed. Return fee confirmed: existing slabs recalculated on the eligible returned-item amount plus 5%; cap at the eligible amount. Implementation/activation remains gated by isolated financial tests and refund-policy review.
- [ ] Stage 6: extend administration/notifications, run full regression and financial/concurrency tests, review release. Live acceptance waits for backup evidence and successful isolated tests; SMS testing waits for provider configuration.

- [x] Review Part 17 and amend the plan/memory with category eligibility, partial returns, inspected-stock holds, proof, cancellation/reassignment, settlement reconciliation, wallet legal exceptions, monitoring, performance, and end-to-end simulations.
- [ ] Part 17 implementation belongs in the existing test version (owner confirmed); waits for the addendum to be submitted in that draft’s chat, then its implementation and test report. No main/live app changes.
- [ ] Policy-dependent safeguards: return fee settings confirmed (existing slabs plus 5%); await cancellation financial policy, applicable wallet/refund legal review, and confirmed delivery capacity before enabling those new rules. Additional ad-hoc API throttling awaits tradeoff approval.
