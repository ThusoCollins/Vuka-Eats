/**
 * Area-based delivery quote composition.
 *
 * The authoritative delivery fee is configured for the selected delivery area
 * and must be loaded by a trusted server-side operation. This module only
 * composes validated integer-cent amounts; it never derives a fee from GPS,
 * straight-line distance, road distance, ETA, or a client-supplied area label.
 */

function requireNonNegativeCents(value, field) {
  if (!Number.isSafeInteger(value) || value < 0) {
    throw new TypeError(`${field} must be a non-negative integer number of cents.`);
  }
  return value;
}

export function createAreaDeliveryQuote({
  areaId,
  deliveryFeeCents,
  subtotalCents,
  serviceFeeCents = 1000,
}) {
  if (typeof areaId !== 'string' || areaId.trim() === '') {
    throw new TypeError('A canonical delivery area ID is required.');
  }

  const delivery = requireNonNegativeCents(deliveryFeeCents, 'deliveryFeeCents');
  const subtotal = requireNonNegativeCents(subtotalCents, 'subtotalCents');
  const service = requireNonNegativeCents(serviceFeeCents, 'serviceFeeCents');

  const totalCents = subtotal + delivery + service;
  if (!Number.isSafeInteger(totalCents)) {
    throw new RangeError('The calculated order total exceeds the safe integer range.');
  }

  return Object.freeze({
    areaId: areaId.trim(),
    subtotalCents: subtotal,
    deliveryFeeCents: delivery,
    serviceFeeCents: service,
    totalCents,
    pricingBasis: 'delivery-area',
  });
}
