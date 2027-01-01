/**
 * Distance-based delivery quote composition.
 *
 * This pure domain function accepts a routed road distance returned by a
 * trusted server-side routing adapter. It does not calculate routes, infer
 * coordinates, or accept client-authoritative prices.
 */

function requireNonNegativeCents(value, field) {
  if (!Number.isSafeInteger(value) || value < 0) {
    throw new TypeError(`${field} must be a non-negative integer number of cents.`);
  }
  return value;
}

function requirePositiveInteger(value, field) {
  if (!Number.isSafeInteger(value) || value <= 0) {
    throw new TypeError(`${field} must be a positive integer.`);
  }
  return value;
}

export function createDistanceDeliveryQuote({
  routeDistanceMeters,
  routeDurationSeconds,
  routeProvider,
  pricingPolicyVersion,
  baseFeeCents,
  perKmRateCents,
  minimumFeeCents = 0,
  maximumFeeCents = null,
  billingIncrementMeters = 1000,
  subtotalCents,
  serviceFeeCents = 0,
}) {
  requirePositiveInteger(routeDistanceMeters, 'routeDistanceMeters');
  requirePositiveInteger(routeDurationSeconds, 'routeDurationSeconds');
  if (typeof routeProvider !== 'string' || routeProvider.trim() === '') {
    throw new TypeError('A trusted route provider identifier is required.');
  }
  if (typeof pricingPolicyVersion !== 'string' || pricingPolicyVersion.trim() === '') {
    throw new TypeError('A pricing policy version is required.');
  }

  const base = requireNonNegativeCents(baseFeeCents, 'baseFeeCents');
  const rate = requireNonNegativeCents(perKmRateCents, 'perKmRateCents');
  const minimum = requireNonNegativeCents(minimumFeeCents, 'minimumFeeCents');
  const subtotal = requireNonNegativeCents(subtotalCents, 'subtotalCents');
  const service = requireNonNegativeCents(serviceFeeCents, 'serviceFeeCents');
  const increment = requirePositiveInteger(billingIncrementMeters, 'billingIncrementMeters');
  const maximum = maximumFeeCents === null
    ? null
    : requireNonNegativeCents(maximumFeeCents, 'maximumFeeCents');

  if (maximum !== null && maximum < minimum) {
    throw new RangeError('maximumFeeCents cannot be lower than minimumFeeCents.');
  }

  const billableDistanceMeters = Math.ceil(routeDistanceMeters / increment) * increment;
  const distanceFeeCents = Math.ceil((billableDistanceMeters / 1000) * rate);
  const uncappedDeliveryFeeCents = Math.max(minimum, base + distanceFeeCents);
  const deliveryFeeCents = maximum === null
    ? uncappedDeliveryFeeCents
    : Math.min(maximum, uncappedDeliveryFeeCents);
  const totalCents = subtotal + deliveryFeeCents + service;

  if (![billableDistanceMeters, distanceFeeCents, deliveryFeeCents, totalCents]
    .every(Number.isSafeInteger)) {
    throw new RangeError('The calculated quote exceeds the safe integer range.');
  }

  return Object.freeze({
    subtotalCents: subtotal,
    routeProvider: routeProvider.trim(),
    pricingPolicyVersion: pricingPolicyVersion.trim(),
    routeDistanceMeters,
    routeDurationSeconds,
    billableDistanceMeters,
    baseFeeCents: base,
    perKmRateCents: rate,
    distanceFeeCents,
    deliveryFeeCents,
    serviceFeeCents: service,
    totalCents,
    pricingBasis: 'routed-road-distance',
  });
}
