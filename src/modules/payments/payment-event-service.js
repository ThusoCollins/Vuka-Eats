import {
  assertPaymentProviderAdapter,
  assertProviderEventMatchesPayment,
  normalizeVerifiedProviderEvent,
} from './payment-contract.js';

function requireFunction(value, name) {
  if (typeof value !== 'function') throw new TypeError(`Payment repository must implement ${name}().`);
}

async function sha256Hex(bytes) {
  const digest = await globalThis.crypto.subtle.digest('SHA-256', bytes);
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, '0')).join('');
}

function toBytes(rawBody) {
  if (rawBody instanceof Uint8Array) return rawBody;
  if (typeof rawBody === 'string') return new TextEncoder().encode(rawBody);
  throw new TypeError('The original webhook request body is required as bytes or text.');
}

/**
 * Orchestrates verified provider notifications and provider-side reconciliation.
 *
 * The repository methods are transaction boundaries, not simple CRUD calls:
 * recordVerifiedEvent() must deduplicate and apply the legal state transition in
 * one database transaction. applyReconciliationSnapshot() must do the same for
 * an authoritative provider lookup. Neither operation may trust browser input.
 */
export function createPaymentEventService({ provider: providerInput, repository }) {
  const provider = assertPaymentProviderAdapter(providerInput);
  for (const method of [
    'findAttemptByProviderReference',
    'recordVerifiedEvent',
    'getAttemptById',
    'applyReconciliationSnapshot',
  ]) requireFunction(repository?.[method], method);

  async function applyVerifiedEvent(event, source, payloadSha256) {
    const normalized = normalizeVerifiedProviderEvent(event);
    const attempt = await repository.findAttemptByProviderReference({
      provider: provider.id,
      providerReference: normalized.providerReference,
    });
    if (!attempt) throw new Error('No payment attempt matches the provider reference.');
    assertProviderEventMatchesPayment(normalized, attempt);

    return repository.recordVerifiedEvent({
      attemptId: attempt.id,
      provider: provider.id,
      eventId: normalized.eventId,
      eventType: normalized.state,
      payloadSha256,
      normalizedEvent: normalized,
      source,
    });
  }

  return Object.freeze({
    async handleWebhook({ rawBody, headers }) {
      const bytes = toBytes(rawBody);
      // The adapter must authenticate the exact, unmodified request bytes and
      // enforce the provider's timestamp/replay rules before returning an event.
      const verifiedEvent = await provider.verifyWebhook({ rawBody: bytes, headers });
      const payloadSha256 = await sha256Hex(bytes);
      return applyVerifiedEvent(verifiedEvent, 'webhook', payloadSha256);
    },

    async reconcilePayment({ attemptId }) {
      if (typeof attemptId !== 'string' || !attemptId.trim()) {
        throw new TypeError('A payment attempt ID is required for reconciliation.');
      }
      const attempt = await repository.getAttemptById({ attemptId });
      if (!attempt || attempt.provider !== provider.id || !attempt.providerReference) {
        throw new Error('The payment attempt is not reconcilable by this provider.');
      }

      // fetchPayment() must return provider-authenticated server-to-server data.
      const providerSnapshot = await provider.fetchPayment({
        providerReference: attempt.providerReference,
        idempotencyKey: attempt.idempotencyKey,
      });
      const normalized = normalizeVerifiedProviderEvent(providerSnapshot);
      assertProviderEventMatchesPayment(normalized, attempt);

      return repository.applyReconciliationSnapshot({
        attemptId: attempt.id,
        provider: provider.id,
        eventId: normalized.eventId,
        normalizedEvent: normalized,
        source: 'reconciliation',
      });
    },
  });
}
