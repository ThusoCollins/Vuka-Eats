import assert from 'node:assert/strict';
import test from 'node:test';
import { webcrypto, randomUUID } from 'node:crypto';

import { createDeliveryQuoteService } from '../../src/modules/delivery-pricing/delivery-quote-service.js';

const actor = { userId: 'customer-test-001' };
const store = {
  id: 'store-test-001',
  isOrderable: true,
  pickupLocationVerifiedAt: '2027-01-01T00:00:00.000Z',
  pickupPoint: { latitude: -23.1165225, longitude: 30.4058075 },
};
const destination = {
  id: 'address-test-001',
  isConfirmed: true,
  confirmedAt: '2027-01-01T00:00:00.000Z',
  canonicalAddress: 'Confirmed test address, Tshino',
  point: { latitude: -23.12931, longitude: 30.3646088 },
};
const items = [{ productId: 'product-001', quantity: 2 }];
const policy = {
  version: 'distance-v1',
  baseFeeCents: 1200,
  perKmRateCents: 500,
  serviceFeeCents: 1000,
  minimumFeeCents: 0,
  maximumFeeCents: null,
  billingIncrementMeters: 1000,
};

function makeService(overrides = {}) {
  let currentTime = 1_000_000;
  let quoteRecord = null;
  let currentDestination = destination;
  let currentBasket = [{ productId: 'product-001', productName: 'Test meal', selectedOptions: [], storeId: store.id, isAvailable: true, unitPriceCents: 2500, stockQuantity: 20 }];
  let insertCount = 0;
  let consumeCount = 0;
  const calls = { routes: 0, coverage: 0 };

  const service = createDeliveryQuoteService({
    routingAdapter: {
      provider: 'test-router',
      async getDrivingRoute() {
        calls.routes += 1;
        return { provider: 'test-router', distanceMeters: 6100, durationSeconds: 900 };
      },
    },
    pricingPolicy: policy,
    repository: {
      async insertQuote({ record, actor: owner, context }) {
        assert.deepEqual(owner, actor);
        quoteRecord = record;
        assert.equal(context.basket.items[0].productName, 'Test meal');
        assert.equal(record.destinationSnapshot.confirmedAt, destination.confirmedAt);
        assert.equal(record.basketSnapshot[0].productName, 'Test meal');
        insertCount += 1;
      },
      async getQuote({ quoteId, actor: owner }) {
        assert.deepEqual(owner, actor);
        return quoteRecord?.quoteId === quoteId ? quoteRecord : null;
      },
      async consumeQuoteAndPlaceOrder(args) {
        consumeCount += 1;
        assert.equal(args.context.deliveryFeeCents, quoteRecord.quote.deliveryFeeCents);
        assert.equal(args.context.serviceFeeCents, 1000);
        assert.equal(args.context.quoteSnapshot.routeDurationSeconds, 900);
        assert.equal(args.context.quoteSnapshot.quoteId, quoteRecord.quoteId);
        return { orderId: 'order-test-001', totalCents: quoteRecord.quote.totalCents };
      },
    },
    async loadStore({ storeId }) {
      return storeId === store.id ? store : null;
    },
    async loadDestination({ confirmation }) {
      return { ...currentDestination, confirmedAt: confirmation?.confirmedAt ?? currentDestination.confirmedAt };
    },
    async loadPricedBasket() {
      return currentBasket;
    },
    async assertServiceable() {
      calls.coverage += 1;
    },
    cryptoImpl: webcrypto,
    randomUUID,
    now: () => currentTime,
    ...overrides,
  });

  return {
    service,
    calls,
    get quoteRecord() { return quoteRecord; },
    get insertCount() { return insertCount; },
    get consumeCount() { return consumeCount; },
    set currentTime(value) { currentTime = value; },
    set currentDestination(value) { currentDestination = value; },
    set currentBasket(value) { currentBasket = value; },
  };
}

const request = {
  actor,
  storeId: store.id,
  addressId: destination.id,
  items,
};

test('creates and persists a server-priced quote using confirmed, verified locations', async () => {
  const fixture = makeService();
  const result = await fixture.service.quote(request);

  assert.equal(fixture.insertCount, 1);
  assert.equal(result.subtotalCents, 5000);
  assert.equal(result.deliveryFeeCents, 4700);
  assert.equal(result.serviceFeeCents, 1000);
  assert.equal(result.totalCents, 10700);
  assert.equal(fixture.quoteRecord.quote.routeDurationSeconds, 900);
  assert.equal(result.routeDistanceMeters, 6100);
  assert.equal(result.routeDurationSeconds, 900);
  assert.ok(result.quoteId);
  assert.equal(fixture.calls.routes, 1);
  assert.equal(fixture.calls.coverage, 1);
});

test('refuses unverified store pickup points and unconfirmed customer pins', async () => {
  const unverifiedStore = makeService({
    loadStore: async () => ({ ...store, pickupLocationVerifiedAt: null }),
  });
  await assert.rejects(() => unverifiedStore.service.quote(request), /not ready/);
  assert.equal(unverifiedStore.calls.routes, 0);

  const unconfirmedDestination = makeService({
    loadDestination: async () => ({ ...destination, isConfirmed: false }),
  });
  await assert.rejects(() => unconfirmedDestination.service.quote(request), /Confirm the delivery address/);
});

test('rejects a basket when a product price, store, stock or availability is invalid', async () => {
  for (const invalid of [
    [{ productId: 'product-001', storeId: store.id, isAvailable: false, unitPriceCents: 2500, stockQuantity: 20 }],
    [{ productId: 'product-001', storeId: 'another-store', isAvailable: true, unitPriceCents: 2500, stockQuantity: 20 }],
    [{ productId: 'product-001', storeId: store.id, isAvailable: true, unitPriceCents: -1, stockQuantity: 20 }],
    [{ productId: 'product-001', storeId: store.id, isAvailable: true, unitPriceCents: 2500, stockQuantity: 1 }],
    [{ productId: 'product-001', storeId: store.id, isAvailable: true, unitPriceCents: 2500 }],
    [{ productId: 'product-001', storeId: store.id, isAvailable: true, unitPriceCents: 2500, stockQuantity: Number.NaN }],
    [{ productId: 'product-001', storeId: store.id, isAvailable: true, unitPriceCents: 2500, stockQuantity: -1 }],
  ]) {
    const fixture = makeService({ loadPricedBasket: async () => invalid });
    await assert.rejects(() => fixture.service.quote(request));
    assert.equal(fixture.insertCount, 0);
  }
});

test('rejects ambiguous actor identities and missing confirmed destination text', async () => {
  const fixture = makeService();
  await assert.rejects(() => fixture.service.quote({ ...request, actor: null }), /Exactly one verified/);
  await assert.rejects(() => fixture.service.quote({
    ...request,
    actor: { userId: 'customer-test-001', guestSessionId: 'guest-test-001' },
  }), /Exactly one verified/);

  const noAddress = makeService({
    loadDestination: async () => ({ ...destination, canonicalAddress: '' }),
  });
  await assert.rejects(() => noAddress.service.quote(request), /Confirmed delivery address/);
});

test('revalidates store, destination, basket and pricing policy before order placement', async () => {
  const fixture = makeService();
  const quote = await fixture.service.quote(request);
  const result = await fixture.service.placeOrder({ ...request, quoteId: quote.quoteId });
  assert.equal(result.orderId, 'order-test-001');
  assert.equal(fixture.consumeCount, 1);

  const changedBasket = makeService();
  const secondQuote = await changedBasket.service.quote(request);
  changedBasket.currentBasket = [{
    productId: 'product-001', productName: 'Test Meal', storeId: store.id, isAvailable: true, unitPriceCents: 3000, stockQuantity: 20,
  }];
  await assert.rejects(
    () => changedBasket.service.placeOrder({ ...request, quoteId: secondQuote.quoteId }),
    error => error.code === 'QUOTE_CONTEXT_CHANGED',
  );
  assert.equal(changedBasket.consumeCount, 0);
});

test('refuses expired quotes and never reaches transactional order placement', async () => {
  const fixture = makeService();
  const quote = await fixture.service.quote(request);
  fixture.currentTime = Date.parse(quote.expiresAt);
  await assert.rejects(
    () => fixture.service.placeOrder({ ...request, quoteId: quote.quoteId }),
    error => error.code === 'QUOTE_EXPIRED',
  );
  assert.equal(fixture.consumeCount, 0);
});


test('rejects duplicated priced rows and missing products in the server basket response', async () => {
  const requestedItems = [
    { productId: 'product-001', quantity: 2 },
    { productId: 'product-002', quantity: 1 },
  ];
  const duplicatedRows = [
    { productId: 'product-001', productName: 'Test meal', selectedOptions: [], storeId: store.id, isAvailable: true, unitPriceCents: 2500, stockQuantity: 20 },
    { productId: 'product-001', productName: 'Test meal', selectedOptions: [], storeId: store.id, isAvailable: true, unitPriceCents: 2500, stockQuantity: 20 },
  ];
  const fixture = makeService({ loadPricedBasket: async () => duplicatedRows });

  await assert.rejects(
    () => fixture.service.quote({ ...request, items: requestedItems }),
    /unavailable, duplicated/,
  );
  assert.equal(fixture.insertCount, 0);
  assert.equal(fixture.calls.routes, 0);
});
