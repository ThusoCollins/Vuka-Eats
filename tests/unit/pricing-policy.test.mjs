import assert from 'node:assert/strict';
import test from 'node:test';

import { loadDeliveryPricingPolicy } from '../../src/modules/delivery-pricing/pricing-policy.js';

const validEnvironment = {
  DELIVERY_PRICING_POLICY_VERSION: 'distance-v1',
  DELIVERY_BASE_FEE_CENTS: '1200',
  DELIVERY_PER_KM_RATE_CENTS: '500',
};

test('loads explicitly configured delivery rates without inventing commercial defaults', () => {
  assert.deepEqual(loadDeliveryPricingPolicy(validEnvironment), {
    version: 'distance-v1',
    baseFeeCents: 1200,
    perKmRateCents: 500,
    serviceFeeCents: 1000,
    minimumFeeCents: 0,
    maximumFeeCents: null,
    billingIncrementMeters: 1000,
  });
});

test('supports explicit minimum, maximum and billing increment settings', () => {
  assert.deepEqual(loadDeliveryPricingPolicy({
    ...validEnvironment,
    DELIVERY_MINIMUM_FEE_CENTS: '1800',
    DELIVERY_MAXIMUM_FEE_CENTS: '9000',
    DELIVERY_BILLING_INCREMENT_METERS: '500',
  }), {
    version: 'distance-v1',
    baseFeeCents: 1200,
    perKmRateCents: 500,
    serviceFeeCents: 1000,
    minimumFeeCents: 1800,
    maximumFeeCents: 9000,
    billingIncrementMeters: 500,
  });
});

test('requires a policy version, base fee and per-kilometre rate', () => {
  for (const key of [
    'DELIVERY_PRICING_POLICY_VERSION',
    'DELIVERY_BASE_FEE_CENTS',
    'DELIVERY_PER_KM_RATE_CENTS',
  ]) {
    const environment = { ...validEnvironment };
    delete environment[key];
    assert.throws(() => loadDeliveryPricingPolicy(environment), new RegExp(key));
  }
});

test('rejects fractional, negative, unsafe and malformed monetary values', () => {
  for (const value of ['-1', '1.5', '1e3', '01', 'NaN', '9007199254740992']) {
    assert.throws(() => loadDeliveryPricingPolicy({
      ...validEnvironment,
      DELIVERY_BASE_FEE_CENTS: value,
    }));
  }
});

test('rejects invalid fee bounds and billing increments', () => {
  assert.throws(() => loadDeliveryPricingPolicy({
    ...validEnvironment,
    DELIVERY_MINIMUM_FEE_CENTS: '3000',
    DELIVERY_MAXIMUM_FEE_CENTS: '2000',
  }), /cannot be lower/);
  assert.throws(() => loadDeliveryPricingPolicy({
    ...validEnvironment,
    DELIVERY_BILLING_INCREMENT_METERS: '0',
  }), /between 1 and 100000/);
});
