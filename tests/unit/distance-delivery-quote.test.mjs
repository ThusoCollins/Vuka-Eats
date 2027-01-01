import assert from 'node:assert/strict';
import test from 'node:test';

import { createDistanceDeliveryQuote } from '../../src/modules/delivery-pricing/distance-delivery-quote.js';

const baseQuote = {
  routeDistanceMeters: 2400,
  routeDurationSeconds: 360,
  routeProvider: 'routing-provider-test',
  pricingPolicyVersion: 'v1',
  baseFeeCents: 1200,
  perKmRateCents: 500,
  subtotalCents: 10000,
};

test('calculates delivery price from billable routed road distance', () => {
  const quote = createDistanceDeliveryQuote(baseQuote);

  assert.deepEqual(quote, {
    subtotalCents: 10000,
    routeProvider: 'routing-provider-test',
    pricingPolicyVersion: 'v1',
    routeDistanceMeters: 2400,
    routeDurationSeconds: 360,
    billableDistanceMeters: 3000,
    baseFeeCents: 1200,
    perKmRateCents: 500,
    distanceFeeCents: 1500,
    deliveryFeeCents: 2700,
    serviceFeeCents: 0,
    totalCents: 12700,
    pricingBasis: 'routed-road-distance',
  });
});

test('applies a configured minimum and maximum delivery fee', () => {
  const minimum = createDistanceDeliveryQuote({
    ...baseQuote,
    routeDistanceMeters: 100,
    minimumFeeCents: 2500,
  });
  const maximum = createDistanceDeliveryQuote({
    ...baseQuote,
    routeDistanceMeters: 20000,
    maximumFeeCents: 6000,
  });

  assert.equal(minimum.deliveryFeeCents, 2500);
  assert.equal(maximum.deliveryFeeCents, 6000);
});

test('uses configured distance billing increments', () => {
  const quote = createDistanceDeliveryQuote({
    ...baseQuote,
    routeDistanceMeters: 2100,
    billingIncrementMeters: 500,
  });

  assert.equal(quote.billableDistanceMeters, 2500);
  assert.equal(quote.distanceFeeCents, 1250);
});

test('keeps optional platform/service fee separate and defaults it to zero', () => {
  const noServiceFee = createDistanceDeliveryQuote(baseQuote);
  const withServiceFee = createDistanceDeliveryQuote({
    ...baseQuote,
    serviceFeeCents: 350,
  });

  assert.equal(noServiceFee.serviceFeeCents, 0);
  assert.equal(withServiceFee.serviceFeeCents, 350);
  assert.equal(withServiceFee.deliveryFeeCents, noServiceFee.deliveryFeeCents);
  assert.equal(withServiceFee.totalCents - noServiceFee.totalCents, 350);
});

test('rejects missing route provenance or pricing policy version', () => {
  assert.throws(() => createDistanceDeliveryQuote({
    ...baseQuote,
    routeDurationSeconds: 0,
  }), /routeDurationSeconds/);
  assert.throws(() => createDistanceDeliveryQuote({
    ...baseQuote,
    routeProvider: '',
  }), /route provider identifier/);
  assert.throws(() => createDistanceDeliveryQuote({
    ...baseQuote,
    pricingPolicyVersion: '',
  }), /pricing policy version/);
});

test('rejects invalid distance, rate and fee configuration', () => {
  for (const routeDistanceMeters of [0, -1, 1.5, '2400', Number.NaN]) {
    assert.throws(() => createDistanceDeliveryQuote({
      ...baseQuote,
      routeDistanceMeters,
    }), /positive integer/);
  }
  assert.throws(() => createDistanceDeliveryQuote({
    ...baseQuote,
    perKmRateCents: -1,
  }), /non-negative integer/);
  assert.throws(() => createDistanceDeliveryQuote({
    ...baseQuote,
    minimumFeeCents: 3000,
    maximumFeeCents: 2000,
  }), /cannot be lower/);
});

test('rejects totals outside the safe integer range', () => {
  assert.throws(() => createDistanceDeliveryQuote({
    ...baseQuote,
    subtotalCents: Number.MAX_SAFE_INTEGER,
    baseFeeCents: 1,
  }), /safe integer range/);
});
