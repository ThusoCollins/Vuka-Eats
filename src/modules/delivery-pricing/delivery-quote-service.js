import {
  createDistanceDeliveryQuote,
} from './distance-delivery-quote.js';
import {
  createDeliveryQuoteRecord,
  getUsableDeliveryQuote,
} from './quote-lifecycle.js';

function requireString(value, field) {
  if (typeof value !== 'string' || !value.trim()) {
    throw new TypeError(`${field} is required.`);
  }
  return value.trim();
}

function requirePoint(point, field) {
  if (!point || !Number.isFinite(point.latitude) || !Number.isFinite(point.longitude)
      || Math.abs(point.latitude) > 90 || Math.abs(point.longitude) > 180) {
    throw new TypeError(`${field} must be a valid WGS84 point.`);
  }
  return Object.freeze({ latitude: point.latitude, longitude: point.longitude });
}

function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical);
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.keys(value).sort().map(key => [key, canonical(value[key])]));
  }
  return value;
}

async function sha256Fingerprint(value, cryptoImpl) {
  const bytes = new TextEncoder().encode(JSON.stringify(canonical(value)));
  const digest = await cryptoImpl.subtle.digest('SHA-256', bytes);
  return [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, '0')).join('');
}

function normalizeBasketLines(requestedItems, pricedItems, storeId) {
  if (!Array.isArray(requestedItems) || requestedItems.length < 1 || requestedItems.length > 30) {
    throw new TypeError('The basket must contain between 1 and 30 items.');
  }
  if (!Array.isArray(pricedItems) || pricedItems.length !== requestedItems.length) {
    throw new Error('The server could not validate every basket item.');
  }

  const requested = new Map();
  for (const item of requestedItems) {
    const productId = requireString(item?.productId, 'productId');
    if (!Number.isSafeInteger(item.quantity) || item.quantity < 1 || item.quantity > 20
        || requested.has(productId)) {
      throw new TypeError('Basket items must have unique products and valid quantities.');
    }
    requested.set(productId, item);
  }

  const pricedProductIds = new Set();
  const normalized = pricedItems.map(item => {
    const productId = requireString(item.productId, 'priced productId');
    const requestedItem = requested.get(productId);
    const quantity = requestedItem?.quantity;
    const validStock = item.stockQuantity === null
      || (Number.isSafeInteger(item.stockQuantity) && item.stockQuantity >= quantity);
    if (!requestedItem || pricedProductIds.has(productId)
        || item.storeId !== storeId || item.isAvailable !== true
        || !Number.isSafeInteger(item.unitPriceCents) || item.unitPriceCents < 0
        || !validStock) {
      throw new Error('A basket item is unavailable, duplicated, or its price or store has changed.');
    }
    const productName = requireString(item.productName, 'priced productName');
    const selectedOptions = requestedItem.selectedOptions ?? item.selectedOptions ?? [];
    if (!Array.isArray(selectedOptions) || selectedOptions.length > 20) {
      throw new Error('A basket item contains invalid selected options.');
    }
    pricedProductIds.add(productId);
    return Object.freeze({
      productId,
      quantity,
      unitPriceCents: item.unitPriceCents,
      productName,
      selectedOptions: Object.freeze([...selectedOptions]),
    });
  });

  if (normalized.length !== requested.size || pricedProductIds.size !== requested.size
      || [...requested.keys()].some(productId => !pricedProductIds.has(productId))) {
    throw new Error('The server could not validate every basket item.');
  }
  normalized.sort((a, b) => a.productId.localeCompare(b.productId));
  const subtotalCents = normalized.reduce(
    (sum, item) => sum + item.unitPriceCents * item.quantity,
    0,
  );
  if (!Number.isSafeInteger(subtotalCents)) {
    throw new RangeError('The basket subtotal exceeds the safe integer range.');
  }
  return Object.freeze({ items: Object.freeze(normalized), subtotalCents });
}

/**
 * Server-side quote orchestration. All loaders must query authoritative data;
 * browser-submitted prices, coordinates, fingerprints and fee amounts are ignored.
 *
 * Repository contract:
 * - insertQuote(record) persists the full server-owned quote record.
 * - getQuote(quoteId, actor) enforces quote ownership/access.
 * - consumeQuoteAndPlaceOrder(...) must lock, revalidate and consume the quote
 *   in the same database transaction as order/payment/ledger creation.
 */
export function createDeliveryQuoteService({
  routingAdapter,
  pricingPolicy,
  repository,
  loadStore,
  loadDestination,
  loadPricedBasket,
  assertServiceable,
  cryptoImpl = globalThis.crypto,
  randomUUID = () => cryptoImpl.randomUUID(),
  now = () => Date.now(),
  quoteTtlMs = 5 * 60 * 1000,
}) {
  if (!routingAdapter?.getDrivingRoute || !repository?.insertQuote
      || !repository?.getQuote || !repository?.consumeQuoteAndPlaceOrder
      || typeof loadStore !== 'function' || typeof loadDestination !== 'function'
      || typeof loadPricedBasket !== 'function' || typeof assertServiceable !== 'function'
      || !cryptoImpl?.subtle?.digest || typeof randomUUID !== 'function') {
    throw new TypeError('Delivery quote service dependencies are incomplete.');
  }

  async function resolveContext({ actor, storeId, addressId, destinationConfirmation, items }) {
    const hasUserIdentity = typeof actor?.userId === 'string' && actor.userId.trim() !== '';
    const hasGuestIdentity = typeof actor?.guestSessionId === 'string'
      && actor.guestSessionId.trim() !== '';
    if (hasUserIdentity === hasGuestIdentity) {
      throw new TypeError('Exactly one verified customer or guest checkout identity is required.');
    }
    const storeKey = requireString(storeId, 'storeId');
    const store = await loadStore({ storeId: storeKey, actor });
    if (!store || store.id !== storeKey || store.isOrderable !== true
        || !store.pickupLocationVerifiedAt) {
      throw new Error('This store is not ready to accept distance-priced delivery orders.');
    }
    const origin = requirePoint(store.pickupPoint, 'Store pickup location');

    const destination = await loadDestination({
      actor,
      addressId: addressId ?? null,
      confirmation: destinationConfirmation ?? null,
    });
    if (!destination || destination.isConfirmed !== true
        || !destination.confirmedAt) {
      throw new Error('Confirm the delivery address and map pin before requesting a quote.');
    }
    const destinationPoint = requirePoint(destination.point, 'Customer delivery location');
    requireString(destination.canonicalAddress, 'Confirmed delivery address');

    const basket = normalizeBasketLines(
      items,
      await loadPricedBasket({ items, storeId: storeKey, actor }),
      storeKey,
    );
    await assertServiceable({ store, destination, origin, destinationPoint, actor });

    return { store, destination, origin, destinationPoint, basket };
  }

  async function quote(input) {
    const context = await resolveContext(input);
    const route = await routingAdapter.getDrivingRoute(
      context.origin,
      context.destinationPoint,
    );
    const calculated = createDistanceDeliveryQuote({
      routeDistanceMeters: route.distanceMeters,
      routeDurationSeconds: route.durationSeconds,
      routeProvider: route.provider || routingAdapter.provider,
      pricingPolicyVersion: pricingPolicy.version,
      baseFeeCents: pricingPolicy.baseFeeCents,
      perKmRateCents: pricingPolicy.perKmRateCents,
      minimumFeeCents: pricingPolicy.minimumFeeCents,
      maximumFeeCents: pricingPolicy.maximumFeeCents,
      billingIncrementMeters: pricingPolicy.billingIncrementMeters,
      subtotalCents: context.basket.subtotalCents,
      serviceFeeCents: pricingPolicy.serviceFeeCents,
    });

    const destinationFingerprint = await sha256Fingerprint({
      addressId: context.destination.id ?? null,
      addressText: context.destination.canonicalAddress,
      latitude: context.destinationPoint.latitude,
      longitude: context.destinationPoint.longitude,
      confirmedAt: context.destination.confirmedAt,
    }, cryptoImpl);
    const basketFingerprint = await sha256Fingerprint({
      storeId: context.store.id,
      items: context.basket.items,
      subtotalCents: context.basket.subtotalCents,
    }, cryptoImpl);

    const issuedAtMs = now();
    const baseRecord = createDeliveryQuoteRecord({
      quoteId: randomUUID(),
      storeId: context.store.id,
      destinationFingerprint,
      basketFingerprint,
      pricingPolicyVersion: pricingPolicy.version,
      quote: calculated,
      issuedAtMs,
      ttlMs: quoteTtlMs,
    });
    const record = Object.freeze({
      ...baseRecord,
      destinationSnapshot: Object.freeze({
        addressLine: context.destination.addressLine ?? context.destination.canonicalAddress,
        latitude: context.destinationPoint.latitude,
        longitude: context.destinationPoint.longitude,
        confirmedAt: context.destination.confirmedAt,
        suburb: context.destination.suburb ?? null,
        city: context.destination.city ?? null,
        province: context.destination.province ?? null,
        postalCode: context.destination.postalCode ?? null,
      }),
      basketSnapshot: context.basket.items,
    });
    await repository.insertQuote({
      record,
      actor: input.actor,
      context,
    });

    return Object.freeze({
      quoteId: record.quoteId,
      issuedAt: new Date(record.issuedAtMs).toISOString(),
      expiresAt: new Date(record.expiresAtMs).toISOString(),
      subtotalCents: calculated.subtotalCents,
      deliveryFeeCents: calculated.deliveryFeeCents,
      serviceFeeCents: calculated.serviceFeeCents,
      totalCents: calculated.totalCents,
      routeDistanceMeters: calculated.routeDistanceMeters,
      routeDurationSeconds: calculated.routeDurationSeconds,
      pricingPolicyVersion: calculated.pricingPolicyVersion,
    });
  }

  async function placeOrder(input) {
    const quoteId = requireString(input?.quoteId, 'quoteId');
    const record = await repository.getQuote({ quoteId, actor: input.actor });
    if (!record) {
      throw new Error('The delivery quote could not be found for this checkout session.');
    }
    const destinationConfirmation = {
      ...(input.destinationConfirmation ?? {}),
      confirmed: true,
      confirmedAt: record.destinationSnapshot?.confirmedAt
        ?? input.destinationConfirmation?.confirmedAt,
    };
    const context = await resolveContext({ ...input, destinationConfirmation });
    const destinationFingerprint = await sha256Fingerprint({
      addressId: context.destination.id ?? null,
      addressText: context.destination.canonicalAddress,
      latitude: context.destinationPoint.latitude,
      longitude: context.destinationPoint.longitude,
      confirmedAt: context.destination.confirmedAt,
    }, cryptoImpl);
    const basketFingerprint = await sha256Fingerprint({
      storeId: context.store.id,
      items: context.basket.items,
      subtotalCents: context.basket.subtotalCents,
    }, cryptoImpl);
    const validQuote = getUsableDeliveryQuote(record, {
      storeId: context.store.id,
      destinationFingerprint,
      basketFingerprint,
      pricingPolicyVersion: pricingPolicy.version,
      nowMs: now(),
    });

    // The repository implementation must re-check expiry, ownership and all
    // fingerprints under row lock inside the same transaction as order creation.
    return repository.consumeQuoteAndPlaceOrder({
      quoteId,
      actor: input.actor,
      context: {
        storeId: context.store.id,
        addressId: context.destination.id ?? null,
        items: context.basket.items,
        subtotalCents: context.basket.subtotalCents,
        destination: context.destination,
        customerNote: input.customerNote ?? null,
        destinationFingerprint,
        basketFingerprint,
        pricingPolicyVersion: pricingPolicy.version,
        deliveryFeeCents: validQuote.deliveryFeeCents,
        serviceFeeCents: validQuote.serviceFeeCents,
        totalCents: validQuote.totalCents,
        routeDistanceMeters: validQuote.routeDistanceMeters,
        routeDurationSeconds: validQuote.routeDurationSeconds,
        routeProvider: validQuote.routeProvider,
        quoteSnapshot: Object.freeze({
          quoteId: record.quoteId,
          issuedAtMs: record.issuedAtMs,
          expiresAtMs: record.expiresAtMs,
          ...validQuote,
        }),
      },
      nowMs: now(),
    });
  }

  return Object.freeze({ quote, placeOrder });
}
