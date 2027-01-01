import assert from 'node:assert/strict';
import test from 'node:test';

import {
  createDeliveryQuoteRecord,
  DELIVERY_QUOTE_MAX_TTL_MS,
  DeliveryQuoteError,
  getUsableDeliveryQuote,
} from '../../src/modules/delivery-pricing/quote-lifecycle.js';

const quote = Object.freeze({
  subtotalCents: 10000,
  deliveryFeeCents: 2700,
  serviceFeeCents: 1000,
  totalCents: 13700,
  routeProvider: 'routing-provider-test',
  routeDistanceMeters: 2400,
  routeDurationSeconds: 360,
  pricingPolicyVersion: 'distance-v1',
});

const context = {
  quoteId: 'quote-test-001',
  storeId: 'store-test-001',
  destinationFingerprint: 'destination-sha256-test',
  basketFingerprint: 'basket-sha256-test',
  pricingPolicyVersion: 'distance-v1',
  quote,
  issuedAtMs: 1_000_000,
  ttlMs: 60_000,
};

function createRecord(overrides = {}) {
  return createDeliveryQuoteRecord({ ...context, ...overrides });
}

function validate(record, overrides = {}) {
  return getUsableDeliveryQuote(record, {
    storeId: context.storeId,
    destinationFingerprint: context.destinationFingerprint,
    basketFingerprint: context.basketFingerprint,
    pricingPolicyVersion: context.pricingPolicyVersion,
    nowMs: 1_030_000,
    ...overrides,
  });
}

test('creates a quote record with bounded expiry and immutable quote snapshot', () => {
  const record = createRecord();

  assert.equal(record.expiresAtMs, 1_060_000);
  assert.equal(validate(record), record.quote);
  assert.ok(Object.isFrozen(record));
  assert.ok(Object.isFrozen(record.quote));
});

test('rejects a quote after its expiry instant', () => {
  const record = createRecord();

  assert.throws(
    () => validate(record, { nowMs: record.expiresAtMs }),
    error => error instanceof DeliveryQuoteError && error.code === 'QUOTE_EXPIRED',
  );
});

test('rejects a quote before its issue time and rejects corrupted expiry metadata', () => {
  const record = createRecord();

  assert.throws(
    () => validate(record, { nowMs: record.issuedAtMs - 1 }),
    error => error instanceof DeliveryQuoteError && error.code === 'QUOTE_NOT_ACTIVE',
  );
  assert.throws(
    () => validate({ ...record, expiresAtMs: record.issuedAtMs + DELIVERY_QUOTE_MAX_TTL_MS + 1 }),
    error => error instanceof DeliveryQuoteError && error.code === 'QUOTE_INVALID',
  );
});

test('rejects a quote when store, destination, basket or policy changes', () => {
  const record = createRecord();

  for (const overrides of [
    { storeId: 'another-store' },
    { destinationFingerprint: 'another-destination' },
    { basketFingerprint: 'another-basket' },
    { pricingPolicyVersion: 'distance-v2' },
  ]) {
    assert.throws(
      () => validate(record, overrides),
      error => error instanceof DeliveryQuoteError && error.code === 'QUOTE_CONTEXT_CHANGED',
    );
  }
});

test('rejects missing, malformed and policy-mismatched quote records', () => {
  assert.throws(
    () => validate(null),
    error => error instanceof DeliveryQuoteError && error.code === 'QUOTE_NOT_FOUND',
  );
  assert.throws(
    () => createRecord({ quote: { ...quote, pricingPolicyVersion: 'old-policy' } }),
    /server-calculated quote/,
  );
  assert.throws(
    () => validate({ ...createRecord(), quote: { ...quote, pricingPolicyVersion: 'old-policy' } }),
    error => error instanceof DeliveryQuoteError && error.code === 'QUOTE_INVALID',
  );
});

test('enforces a short, bounded quote lifetime and valid server inputs', () => {
  assert.throws(() => createRecord({ ttlMs: 0 }), /ttlMs/);
  assert.throws(() => createRecord({ ttlMs: DELIVERY_QUOTE_MAX_TTL_MS + 1 }), /ttlMs/);
  assert.throws(() => createRecord({ quoteId: ' ' }), /quoteId/);
  assert.throws(() => createRecord({ issuedAtMs: -1 }), /issuedAtMs/);
  assert.throws(() => createRecord({ quote: { ...quote, routeDurationSeconds: 0 } }), /server-calculated quote/);
  assert.throws(() => validate({ ...createRecord(), quote: { ...quote, totalCents: 12700 } }),
    error => error instanceof DeliveryQuoteError && error.code === 'QUOTE_INVALID');
});
