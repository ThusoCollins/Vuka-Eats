/**
 * Load and validate delivery-pricing policy from server environment values.
 * No commercial rates are defaulted: base fee, per-kilometre rate and policy
 * version must be deliberately configured by the operator.
 */

function requiredInteger(env, key, { minimum = 0, maximum = Number.MAX_SAFE_INTEGER } = {}) {
  const raw = env[key];
  if (typeof raw !== 'string' || !/^(0|[1-9]\d*)$/.test(raw.trim())) {
    throw new TypeError(`${key} must be configured as a whole-number integer.`);
  }
  const value = Number(raw.trim());
  if (!Number.isSafeInteger(value) || value < minimum || value > maximum) {
    throw new RangeError(`${key} must be between ${minimum} and ${maximum}.`);
  }
  return value;
}

function optionalInteger(env, key, fallback, options) {
  if (env[key] === undefined || env[key] === '') return fallback;
  return requiredInteger(env, key, options);
}

export function loadDeliveryPricingPolicy(env) {
  if (!env || typeof env !== 'object') {
    throw new TypeError('A server environment configuration object is required.');
  }
  const version = env.DELIVERY_PRICING_POLICY_VERSION;
  if (typeof version !== 'string' || version.trim() === '') {
    throw new TypeError('DELIVERY_PRICING_POLICY_VERSION must be configured.');
  }

  const baseFeeCents = requiredInteger(env, 'DELIVERY_BASE_FEE_CENTS');
  const perKmRateCents = requiredInteger(env, 'DELIVERY_PER_KM_RATE_CENTS');
  // Existing Dash Express business rule: fixed, non-percentage R10 service fee.
  const serviceFeeCents = 1000;
  const minimumFeeCents = optionalInteger(env, 'DELIVERY_MINIMUM_FEE_CENTS', 0);
  const maximumFeeCents = env.DELIVERY_MAXIMUM_FEE_CENTS === undefined
    || env.DELIVERY_MAXIMUM_FEE_CENTS === ''
    ? null
    : requiredInteger(env, 'DELIVERY_MAXIMUM_FEE_CENTS');
  const billingIncrementMeters = optionalInteger(
    env,
    'DELIVERY_BILLING_INCREMENT_METERS',
    1000,
    { minimum: 1, maximum: 100000 },
  );

  if (maximumFeeCents !== null && maximumFeeCents < minimumFeeCents) {
    throw new RangeError('DELIVERY_MAXIMUM_FEE_CENTS cannot be lower than the minimum fee.');
  }

  return Object.freeze({
    version: version.trim(),
    baseFeeCents,
    perKmRateCents,
    serviceFeeCents,
    minimumFeeCents,
    maximumFeeCents,
    billingIncrementMeters,
  });
}
