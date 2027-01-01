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
  serviceFeeCents,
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

  // Use integer arithmetic throughout so distance rounding cannot be affected
  // by binary floating-point representation at kilometre boundaries.
  const distanceMetersBig = BigInt(routeDistanceMeters);
  const incrementBig = BigInt(increment);
  const billableDistanceMetersBig = (
    (distanceMetersBig + incrementBig - 1n) / incrementBig
  ) * incrementBig;
  const distanceFeeCentsBig = (
    billableDistanceMetersBig * BigInt(rate) + 999n
  ) / 1000n;
  const minimumBig = BigInt(minimum);
  const maximumBig = maximum === null ? null : BigInt(maximum);
  const uncappedDeliveryFeeCentsBig = BigInt(base) + distanceFeeCentsBig;
  const deliveryFeeCentsBig = maximumBig === null
    ? (uncappedDeliveryFeeCentsBig > minimumBig ? uncappedDeliveryFeeCentsBig : minimumBig)
    : (uncappedDeliveryFeeCentsBig > maximumBig
      ? maximumBig
      : (uncappedDeliveryFeeCentsBig > minimumBig ? uncappedDeliveryFeeCentsBig : minimumBig));
  const totalCentsBig = BigInt(subtotal) + deliveryFeeCentsBig + BigInt(service);
  const maxSafeInteger = BigInt(Number.MAX_SAFE_INTEGER);

  if ([billableDistanceMetersBig, distanceFeeCentsBig, deliveryFeeCentsBig, totalCentsBig]
    .some(value => value > maxSafeInteger)) {
    throw new RangeError('The calculated quote exceeds the safe integer range.');
  }

  const billableDistanceMeters = Number(billableDistanceMetersBig);
  const distanceFeeCents = Number(distanceFeeCentsBig);
  const deliveryFeeCents = Number(deliveryFeeCentsBig);
  const totalCents = Number(totalCentsBig);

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
