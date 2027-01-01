# Dash Express payment integration architecture

## Objective

Use one checkout and one reconciled financial ledger while allowing multiple payment methods and payment service providers. Provider integrations must be replaceable without rewriting order creation, merchant accounting, driver earnings, refunds or customer tracking.

This document defines the target architecture. It does not claim that any third-party provider is connected or that funds can currently be collected electronically.

## Customer payment methods

The payment method is a customer-facing choice and is not the payment provider identifier.

Initial method catalogue:

- `card`: debit and credit cards, including supported Visa and Mastercard transactions.
- `capitec_pay`: bank-approved payment initiation through Capitec Pay.
- `instant_eft`: instant bank payment methods supported by the selected provider.
- `manual_eft`: customer transfers funds independently and an authorised Dash Express administrator verifies receipt.

Cash on delivery remains excluded. It is not an enabled method or an implicit fallback.

A provider can support several methods. The same method may eventually be available through more than one provider. Provider selection belongs to server-side configuration, never to a browser-supplied provider name.

## Provider adapter boundary

Each electronic provider adapter must implement:

- `createPayment`: create a provider-side payment using a server-generated idempotency key and the authoritative order amount.
- `verifyWebhook`: authenticate the original webhook request using the provider's documented signature and replay-protection requirements, then return a normalized event.
- `fetchPayment`: retrieve the authoritative provider-side transaction state for reconciliation.
- `refundPayment`: required only when the provider declares refund support.

Each adapter must declare its stable provider ID, supported payment methods and explicit capabilities:

- Refund support.
- Partial-refund support.
- Marketplace split support.

The provider-neutral contract is implemented in `src/modules/payments/payment-contract.js`. It validates adapter declarations, payment methods, verified event shape, amount/currency/reference matching and legal state transitions. It is a domain contract, not a live gateway implementation.

## Payment lifecycle and trust boundaries

1. The server creates an order/payment attempt using the authoritative quote and basket snapshot.
2. The server selects an enabled provider and creates the provider payment with a stable idempotency key.
3. The customer completes the provider's hosted or approved payment flow.
4. The provider sends a signed webhook. The server verifies the signature against the unmodified request body.
5. The server deduplicates provider event IDs, checks provider reference, amount and currency against the stored payment attempt, then applies an allowed state transition transactionally.
6. The order becomes eligible for merchant processing only after the payment is confirmed as captured/paid.
7. A reconciliation process compares local records with provider transaction records and identifies missing, duplicated, delayed or reversed events.

A browser redirect or client-side success message is never proof of payment. A webhook is not trusted until its signature and payment details are verified. Webhook processing must be idempotent.

The provider-neutral lifecycle distinguishes initiated, pending, authorized, captured, failed, cancelled, expired, voided, partially refunded, refunded and disputed. Authorisation is not capture. A disputed or partially refunded payment must not be flattened into a simple paid/refunded flag.

## Manual EFT

Manual EFT is a separate payment workflow, not a gateway adapter and not instant EFT.

- Create a pending manual-EFT payment attempt and a unique order reference.
- Show only bank beneficiary details configured and approved by Dash Express administrators.
- Keep the order in `pending_payment`; do not expose it to the merchant or dispatch it.
- A proof-of-payment upload may assist support but is not evidence that funds cleared.
- An authorised administrator independently verifies the credit in the bank account and records the bank statement reference.
- The verification, order transition and financial-ledger update must be one atomic, audited operation.
- Duplicate verification attempts must be idempotent.

The current manual-EFT flow remains the fallback until electronic methods pass provider sandbox, webhook, reconciliation and refund tests.

## Marketplace accounting

Keep payment collection, allocation and settlement distinct.

- Payment collection records what the customer paid and which provider processed it.
- The financial ledger allocates food proceeds, platform fees, delivery revenue/cost, driver earnings, refunds, chargebacks and adjustments.
- Settlement/payout processes move reconciled balances to merchants and drivers.

Do not assume a payment gateway's split-payment feature is a complete marketplace settlement system. Dash Express must verify merchant onboarding, subaccount eligibility, split constraints, settlement timing, reversals, refunds, chargebacks, payout reporting and fees. The one-store-per-order basket rule can simplify the initial split model, but driver earnings and platform allocations still need separate ledger entries and payout controls.

Do not route or hold third-party merchant funds in a Dash Express bank account until banking, payment-provider and South African regulatory requirements have been confirmed. Capitec's published payment-provider FAQ states that a provider receiving funds held on behalf of third parties requires PASA TPPP certification and sponsorship by the relevant bank. Obtain legal/compliance confirmation before selecting an aggregation/settlement model.

## Initial provider evaluation

PayFast is a candidate for a sandbox evaluation, not an approved or integrated provider. Its published product information lists card payments, Capitec Pay and Instant EFT, and documents split payments. Its split-payment documentation states that only one receiving merchant can be allocated per split transaction. That may align with one restaurant per order, but the complete Dash Express settlement model must be proven with the provider.

Also evaluate Peach Payments, Stitch and Netcash against the same requirements. Do not select a provider based only on the number of payment logos shown on its marketing page.

Evaluation checklist:

- South African marketplace/platform onboarding is supported.
- The platform and each merchant can complete required KYC/KYB onboarding.
- Visa and Mastercard debit/credit cards are supported.
- Capitec Pay and other required instant bank methods are supported.
- Marketplace split or controlled settlement supports the one-merchant-per-order model.
- Driver compensation can be paid from reconciled ledger balances without incorrectly splitting the customer charge.
- Signed webhooks, event IDs, transaction lookup and reconciliation exports are available.
- Full/partial refunds, reversals, chargebacks and failed settlements are documented.
- Sandbox credentials and test scenarios are available.
- Pricing, settlement timing, reserves, minimums and dispute fees are commercially acceptable.
- The provider confirms the legal account structure and any PASA/TPPP obligations.

## Persistence requirements before live integration

The current `public.payments` table has provider and provider-reference fields and supports the existing manual-EFT flow. Those fields alone are not a complete multi-attempt payment model.

Before a live provider is enabled, reconcile the live schema and add reviewed, additive persistence for:

- Payment attempts, with a stable internal ID, order ID, method, provider, amount, currency, idempotency key, provider reference and lifecycle state.
- A unique provider-event inbox for webhook deduplication and audit.
- Refund attempts linked to the original payment and provider reference.
- Provider reconciliation records and settlement references.
- Immutable ledger entries for merchant, platform, driver, refund and adjustment allocations.

Keep provider secrets in server-side Supabase secrets, never in Vite/browser environment variables. Only trusted server endpoints may create provider payments, verify callbacks or issue refunds. Do not expose service-role credentials.

Do not create a production migration or change the existing payment RPCs until the real live schema export and historical SQL reconciliation have been completed. The current quote/order migration remains local-first and does not authorise production DDL.

## Current implementation status

- Manual EFT exists as the current customer payment path.
- The provider-neutral method, adapter, event and lifecycle contract is implemented and unit-tested.
- No Capitec Pay, card, Mastercard, Visa, Yoco, PayFast, Peach, Stitch or Netcash adapter is live.
- No provider credentials or production webhooks have been configured.
- No production payment schema, bank account or settlement settings have been changed.
- Distance-quote checkout remains separate work: the public checkout still calls the legacy area-fee quote and manual-EFT order RPC. Do not present road-distance pricing or electronic payment methods as live until the complete server-side path is connected and tested.

## References

- Capitec Pay payment-provider information: https://www.capitecbank.co.za/personal/transact/capitec-pay-payment-provider/
- Capitec Pay provider FAQs and third-party payment provider requirements: https://www.capitecbank.co.za/were-here-to-help/faqs/?selectQuestionSection=Pay+me
- PayFast split-payment feature: https://payfast.io/features/split-payments/
- PayFast developer documentation: https://developers.payfast.co.za/documentation/
- PayFast payment methods and fees: https://payfast.io/fees/
- Netcash payment methods: https://netcash.co.za/services/payment-gateway/payment-methods/


## Payment persistence foundation added to the local migration stream

The additive local-only migration `20270103000000_payment_provider_persistence.sql` introduces three private tables:

- `private.payment_attempts`: multiple attempts per order, explicit customer method/provider, integer-cent amount, ZAR currency, idempotency key, provider reference, lifecycle status and optional hosted-checkout URL.
- `private.payment_provider_events`: unique provider/event identity, normalized event metadata and SHA-256 payload hash for webhook deduplication. Raw webhook bodies and secrets are deliberately not retained.
- `private.payment_refund_attempts`: refund attempts linked to the original payment attempt, with their own idempotency keys, provider references and lifecycle.

All three tables have RLS enabled. Browser roles have no table privileges. The trusted server role has only the access required to manage these private records. The migration is covered by `supabase/tests/payment_provider_persistence.test.sql`.

This is persistence groundwork, not a live provider integration. The trusted server endpoints and transactional RPCs that create attempts, process authenticated events, update the existing public payment/order lifecycle, initiate refunds and reconcile settlements remain to be implemented. The existing `public.payments` records and manual-EFT workflow remain unchanged. No production schema has been modified.


## Provider event orchestration boundary

```js
const service = createPaymentEventService({ provider, repository });
await service.handleWebhook({ rawBody: requestBytes, headers: request.headers });
await service.reconcilePayment({ attemptId });
```

The provider-neutral orchestration service is implemented in
`src/modules/payments/payment-event-service.js` and covered by
`tests/unit/payment-event-service.test.mjs`.

- Webhook verification receives the original request bytes. The adapter must
  validate the provider signature and replay/timestamp rules before returning
  a normalized event.
- The service hashes the original payload for audit correlation, resolves the
  attempt using the provider reference, and checks reference, integer-cent
  amount and currency before calling persistence.
- Reconciliation retrieves the attempt from the server-side repository, asks
  the provider for its authoritative transaction state, and applies the same
  amount/currency/reference checks before persistence.
- The repository methods `recordVerifiedEvent` and
  `applyReconciliationSnapshot` are required to be atomic database
  transactions. They must deduplicate event identity, reject event-ID reuse
  with a different payload, enforce the payment state-transition graph, and
  update the payment/order lifecycle consistently. They must not be
  implemented as separate client-side CRUD calls.
- A webhook or reconciliation response is not itself permission to release an
  order. Only the transaction that commits the verified captured state and
  the corresponding order/payment/ledger transition may make the order
  available to the merchant.
- The orchestration layer does not store raw webhook bodies, expose provider
  secrets, or trust browser redirects.

This is a tested application-layer boundary, not a live webhook endpoint or a
completed database repository. No provider adapter is registered, no
credentials are configured, and no electronic method is enabled. The atomic
Supabase repository/RPC and the order-release transition remain gated on a
canonical live schema export and staging reconciliation; do not deploy this
service or enable a gateway before those pieces and provider-specific sandbox
tests exist.
