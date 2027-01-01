import assert from 'node:assert/strict';
import test from 'node:test';

import {
  assertPaymentProviderAdapter,
  assertPaymentStateTransition,
  assertProviderEventMatchesPayment,
  assertProviderSupportsMethod,
  canTransitionPaymentState,
  normalizePaymentMethod,
  normalizeVerifiedProviderEvent,
} from '../../src/modules/payments/payment-contract.js';

function provider(overrides = {}) {
  return {
    id: 'gateway_test',
    enabled: true,
    supportedMethods: ['card', 'capitec_pay', 'instant_eft'],
    capabilities: {
      supportsRefunds: true,
      supportsPartialRefunds: true,
      supportsMarketplaceSplit: true,
    },
    async createPayment() {},
    async verifyWebhook() {},
    async fetchPayment() {},
    async refundPayment() {},
    ...overrides,
  };
}

test('normalizes only explicitly supported payment methods', () => {
  assert.equal(normalizePaymentMethod(' CARD '), 'card');
  assert.equal(normalizePaymentMethod('manual_eft'), 'manual_eft');
  assert.throws(() => normalizePaymentMethod('cash_on_delivery'), /Unsupported payment method/);
  assert.throws(() => normalizePaymentMethod(''), /required/);
});

test('validates and freezes a provider adapter contract', () => {
  const adapter = assertPaymentProviderAdapter(provider());
  assert.equal(adapter.id, 'gateway_test');
  assert.deepEqual(adapter.supportedMethods, ['card', 'capitec_pay', 'instant_eft']);
  assert.equal(Object.isFrozen(adapter.capabilities), true);
  assert.throws(
    () => assertPaymentProviderAdapter(provider({ verifyWebhook: undefined })),
    /verifyWebhook/,
  );
  assert.throws(
    () => assertPaymentProviderAdapter(provider({
      capabilities: { supportsRefunds: false, supportsPartialRefunds: true, supportsMarketplaceSplit: false },
    })),
    /Partial refunds require refund support/,
  );
  assert.throws(
    () => assertPaymentProviderAdapter(provider({ refundPayment: undefined })),
    /must implement refundPayment/,
  );
});

test('checks provider method availability without assuming one provider per method', () => {
  const adapter = assertPaymentProviderAdapter(provider());
  assert.equal(assertProviderSupportsMethod(adapter, 'capitec_pay'), 'capitec_pay');
  assert.throws(() => assertProviderSupportsMethod(adapter, 'manual_eft'), /does not support/);
  assert.throws(
    () => assertProviderSupportsMethod({ ...adapter, enabled: false }, 'card'),
    /does not support/,
  );
});

test('normalizes a verified provider event into integer-cent and ISO currency fields', () => {
  const event = normalizeVerifiedProviderEvent({
    eventId: 'evt_001',
    providerReference: 'pay_001',
    amountCents: 12550,
    currency: 'zar',
    state: 'captured',
  });
  assert.deepEqual(event, {
    eventId: 'evt_001',
    providerReference: 'pay_001',
    amountCents: 12550,
    currency: 'ZAR',
    state: 'captured',
  });
  assert.equal(Object.isFrozen(event), true);
});

test('rejects malformed or unsupported provider events', () => {
  const valid = {
    eventId: 'evt_001',
    providerReference: 'pay_001',
    amountCents: 12550,
    currency: 'ZAR',
    state: 'captured',
  };
  for (const invalid of [
    { ...valid, eventId: '' },
    { ...valid, providerReference: '' },
    { ...valid, amountCents: 12.5 },
    { ...valid, amountCents: -1 },
    { ...valid, currency: 'R' },
    { ...valid, state: 'unknown' },
  ]) {
    assert.throws(() => normalizeVerifiedProviderEvent(invalid));
  }
});

test('requires provider event reference, amount and currency to match the stored payment', () => {
  const event = {
    eventId: 'evt_001',
    providerReference: 'pay_001',
    amountCents: 12550,
    currency: 'ZAR',
    state: 'captured',
  };
  const payment = { providerReference: 'pay_001', amountCents: 12550, currency: 'ZAR' };
  assert.equal(assertProviderEventMatchesPayment(event, payment).state, 'captured');
  assert.throws(
    () => assertProviderEventMatchesPayment({ ...event, amountCents: 12549 }, payment),
    /does not match/,
  );
  assert.throws(
    () => assertProviderEventMatchesPayment({ ...event, providerReference: 'another' }, payment),
    /does not match/,
  );
});

test('allows forward payment lifecycle transitions and idempotent duplicate states', () => {
  assert.equal(canTransitionPaymentState('pending', 'pending'), false);
  assert.equal(assertPaymentStateTransition('pending', 'captured'), 'captured');
  assert.equal(assertPaymentStateTransition('captured', 'partially_refunded'), 'partially_refunded');
  assert.equal(assertPaymentStateTransition('partially_refunded', 'refunded'), 'refunded');
});

test('rejects regressions and transitions from terminal states', () => {
  assert.equal(canTransitionPaymentState('captured', 'pending'), false);
  assert.throws(() => assertPaymentStateTransition('captured', 'pending'), /Invalid payment state/);
  assert.throws(() => assertPaymentStateTransition('failed', 'captured'), /Invalid payment state/);
  assert.throws(() => assertPaymentStateTransition('refunded', 'captured'), /Invalid payment state/);
  assert.throws(() => assertPaymentStateTransition('pending', 'unknown'), /Unknown payment state/);
});
