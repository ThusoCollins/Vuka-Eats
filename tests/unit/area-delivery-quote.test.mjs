import assert from 'node:assert/strict';
import test from 'node:test';

import { createAreaDeliveryQuote } from '../../src/modules/delivery-pricing/area-delivery-quote.js';

test('uses the configured delivery-area fee and keeps the platform service fee separate', () => {
  const quote = createAreaDeliveryQuote({
    areaId: 'area-tshino',
    deliveryFeeCents: 2500,
    subtotalCents: 12500,
  });

  assert.deepEqual(quote, {
    areaId: 'area-tshino',
    subtotalCents: 12500,
    deliveryFeeCents: 2500,
    serviceFeeCents: 1000,
    totalCents: 26000,
    pricingBasis: 'delivery-area',
  });
});

test('does not vary the delivery fee with any distance or ETA input', () => {
  const quote = createAreaDeliveryQuote({
    areaId: 'area-a',
    deliveryFeeCents: 3100,
    subtotalCents: 10000,
  });

  assert.equal(quote.deliveryFeeCents, 3100);
  assert.equal(Object.hasOwn(quote, 'distanceKm'), false);
  assert.equal(Object.hasOwn(quote, 'etaMinutes'), false);
});

test('allows different configured fees for different areas', () => {
  const firstArea = createAreaDeliveryQuote({
    areaId: 'area-a',
    deliveryFeeCents: 2000,
    subtotalCents: 10000,
  });
  const secondArea = createAreaDeliveryQuote({
    areaId: 'area-b',
    deliveryFeeCents: 3500,
    subtotalCents: 10000,
  });

  assert.equal(firstArea.deliveryFeeCents, 2000);
  assert.equal(secondArea.deliveryFeeCents, 3500);
});

test('requires a canonical area ID and non-negative integer-cent amounts', () => {
  assert.throws(() => createAreaDeliveryQuote({
    areaId: '',
    deliveryFeeCents: 1000,
    subtotalCents: 10000,
  }), /canonical delivery area ID/);

  for (const invalid of [-1, 1.5, '1000', Number.NaN, Number.MAX_SAFE_INTEGER + 1]) {
    assert.throws(() => createAreaDeliveryQuote({
      areaId: 'area-a',
      deliveryFeeCents: invalid,
      subtotalCents: 10000,
    }), /non-negative integer/);
  }
});

test('rejects totals outside the safe integer range', () => {
  assert.throws(() => createAreaDeliveryQuote({
    areaId: 'area-a',
    deliveryFeeCents: Number.MAX_SAFE_INTEGER,
    subtotalCents: 1,
    serviceFeeCents: 0,
  }), /safe integer range/);
});
