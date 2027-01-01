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
  serviceFeeCents: 1000,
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
    serviceFeeCents: 1000,
    totalCents: 13700,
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

test('keeps the explicitly supplied fixed service fee separate from delivery pricing', () => {
  const quote = createDistanceDeliveryQuote(baseQuote);

  assert.equal(quote.serviceFeeCents, 1000);
  assert.equal(quote.deliveryFeeCents, 2700);
  assert.equal(quote.totalCents, 13700);
});

test('rejects an omitted service fee rather than silently charging zero', () => {
  const { serviceFeeCents, ...withoutServiceFee } = baseQuote;
  assert.throws(() => createDistanceDeliveryQuote(withoutServiceFee), /serviceFeeCents/);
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


test('rounds fractional kilometre charges with exact integer arithmetic', () => {
  const quote = createDistanceDeliveryQuote({
    ...baseQuote,
    routeDistanceMeters: 1001,
    billingIncrementMeters: 1,
    perKmRateCents: 1,
  });

  assert.equal(quote.distanceFeeCents, 2);
});

test('rejects distance calculations that exceed safe integer money or distance bounds', () => {
  assert.throws(() => createDistanceDeliveryQuote({
    ...baseQuote,
    routeDistanceMeters: Number.MAX_SAFE_INTEGER,
    billingIncrementMeters: 1,
    perKmRateCents: Number.MAX_SAFE_INTEGER,
  }), /safe integer range/);
});
