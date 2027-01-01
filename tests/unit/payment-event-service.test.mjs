import assert from 'node:assert/strict';
import test from 'node:test';
import { createPaymentEventService } from '../../src/modules/payments/payment-event-service.js';

function setup(overrides = {}) {
  const attempt = {
    id: 'attempt-1',
    provider: 'gateway_test',
    providerReference: 'pay-1',
    idempotencyKey: 'payment-attempt:order-1',
    amountCents: 12550,
    currency: 'ZAR',
  };
  const event = {
    eventId: 'evt-1',
    providerReference: 'pay-1',
    amountCents: 12550,
    currency: 'ZAR',
    state: 'captured',
  };
  const calls = [];
  const repository = {
    async findAttemptByProviderReference(input) {
      calls.push(['find', input]);
      return attempt;
    },
    async recordVerifiedEvent(input) {
      calls.push(['record', input]);
      return { outcome: 'processed', attemptId: input.attemptId };
    },
    async getAttemptById() { return attempt; },
    async applyReconciliationSnapshot(input) {
      calls.push(['reconcile', input]);
      return { outcome: 'reconciled', attemptId: input.attemptId };
    },
    ...overrides.repository,
  };
  const provider = {
    id: 'gateway_test',
    enabled: true,
    supportedMethods: ['card'],
    capabilities: {
      supportsRefunds: false,
      supportsPartialRefunds: false,
      supportsMarketplaceSplit: false,
    },
    async createPayment() {},
    async verifyWebhook(input) {
      calls.push(['verify', input]);
      return event;
    },
    async fetchPayment(input) {
      calls.push(['fetch', input]);
      return event;
    },
    ...overrides.provider,
  };
  return { attempt, event, calls, repository, provider };
}

test('webhook verifies original bytes before looking up and recording a payment', async () => {
  const state = setup();
  const service = createPaymentEventService(state);
  const result = await service.handleWebhook({
    rawBody: '{"id":"evt-1"}',
    headers: { 'x-signature': 'signature' },
  });
  assert.deepEqual(result, { outcome: 'processed', attemptId: 'attempt-1' });
  assert.equal(state.calls[0][0], 'verify');
  assert.equal(state.calls[0][1].rawBody instanceof Uint8Array, true);
  assert.equal(state.calls[1][0], 'find');
  assert.equal(state.calls[2][0], 'record');
  assert.match(state.calls[2][1].payloadSha256, /^[a-f0-9]{64}$/);
  assert.equal(state.calls[2][1].source, 'webhook');
});

test('webhook rejects an amount mismatch before persistence', async () => {
  const state = setup();
  state.provider.verifyWebhook = async () => ({ ...state.event, amountCents: 12549 });
  const service = createPaymentEventService(state);
  await assert.rejects(
    service.handleWebhook({ rawBody: 'signed', headers: {} }),
    /does not match/,
  );
  assert.equal(state.calls.some(([name]) => name === 'record'), false);
});

test('webhook rejects an unknown provider reference', async () => {
  const state = setup();
  state.repository.findAttemptByProviderReference = async () => null;
  const service = createPaymentEventService(state);
  await assert.rejects(
    service.handleWebhook({ rawBody: 'signed', headers: {} }),
    /No payment attempt matches/,
  );
  assert.equal(state.calls.some(([name]) => name === 'record'), false);
});

test('reconciliation fetches provider state and verifies amount and currency', async () => {
  const state = setup();
  const service = createPaymentEventService(state);
  const result = await service.reconcilePayment({ attemptId: 'attempt-1' });
  assert.deepEqual(result, { outcome: 'reconciled', attemptId: 'attempt-1' });
  assert.equal(state.calls[0][0], 'fetch');
  assert.deepEqual(state.calls[0][1], {
    providerReference: 'pay-1',
    idempotencyKey: 'payment-attempt:order-1',
  });
  assert.equal(state.calls[1][0], 'reconcile');
  assert.equal(state.calls[1][1].source, 'reconciliation');
});

test('reconciliation rejects attempts owned by another provider', async () => {
  const state = setup();
  state.repository.getAttemptById = async () => ({ ...state.attempt, provider: 'another_gateway' });
  const service = createPaymentEventService(state);
  await assert.rejects(
    service.reconcilePayment({ attemptId: 'attempt-1' }),
    /not reconcilable/,
  );
  assert.equal(state.calls.some(([name]) => name === 'fetch'), false);
});

test('reconciliation rejects a provider snapshot with a different amount', async () => {
  const state = setup();
  state.provider.fetchPayment = async () => ({ ...state.event, amountCents: 1 });
  const service = createPaymentEventService(state);
  await assert.rejects(
    service.reconcilePayment({ attemptId: 'attempt-1' }),
    /does not match/,
  );
  assert.equal(state.calls.some(([name]) => name === 'reconcile'), false);
});
