import assert from 'node:assert/strict';
import test from 'node:test';

import { createOsrmRoutingAdapter } from '../../src/modules/delivery-pricing/routing-adapter.js';
import { testDeliveryAreas, testStores } from '../fixtures/delivery-location-fixtures.mjs';

const origin = { latitude: -26.1, longitude: 28.2 };
const destination = { latitude: -26.2, longitude: 28.3 };

function mockFetch(handler) {
  return async (url, options) => handler(new URL(url), options);
}

test('requests a driving route and returns road distance and duration', async () => {
  const adapter = createOsrmRoutingAdapter({
    baseUrl: 'https://routing.example.test',
    fetchImpl: mockFetch(async (url, options) => {
      assert.match(url.pathname, /route\/v1\/driving\/28\.2,-26\.1;28\.3,-26\.2$/);
      assert.equal(url.searchParams.get('overview'), 'false');
      assert.equal(options.method, 'GET');
      return new Response(JSON.stringify({
        code: 'Ok',
        routes: [{ distance: 4210.4, duration: 650.2 }],
      }), { status: 200 });
    }),
  });

  assert.deepEqual(await adapter.getDrivingRoute(origin, destination), {
    provider: 'osrm-compatible',
    distanceMeters: 4211,
    durationSeconds: 651,
  });
});

test('rejects missing or invalid WGS84 coordinates', async () => {
  const adapter = createOsrmRoutingAdapter({ baseUrl: 'https://routing.example.test' });
  await assert.rejects(adapter.getDrivingRoute(null, destination), /origin must contain valid WGS84/);
  await assert.rejects(adapter.getDrivingRoute(origin, { latitude: 91, longitude: 28 }), /destination must contain valid WGS84/);
});

test('fails closed when the provider cannot find a route', async () => {
  const adapter = createOsrmRoutingAdapter({
    baseUrl: 'https://routing.example.test',
    fetchImpl: mockFetch(async () => new Response(JSON.stringify({
      code: 'NoRoute',
      routes: [],
    }), { status: 200 })),
  });
  await assert.rejects(adapter.getDrivingRoute(origin, destination), /No valid driving route/);
});

test('fails closed on provider errors and invalid payloads', async () => {
  const unavailable = createOsrmRoutingAdapter({
    baseUrl: 'https://routing.example.test',
    fetchImpl: mockFetch(async () => new Response('upstream error', { status: 503 })),
  });
  await assert.rejects(unavailable.getDrivingRoute(origin, destination), /HTTP 503/);

  const invalidJson = createOsrmRoutingAdapter({
    baseUrl: 'https://routing.example.test',
    fetchImpl: mockFetch(async () => new Response('{invalid', { status: 200 })),
  });
  await assert.rejects(invalidJson.getDrivingRoute(origin, destination), /invalid JSON/);
});

test('requires a secure routing endpoint and bounded timeout', () => {
  assert.throws(() => createOsrmRoutingAdapter({ baseUrl: 'http://routing.example.test' }), /HTTPS/);
  assert.throws(() => createOsrmRoutingAdapter({ baseUrl: 'https://routing.example.test', timeoutMs: 50 }), /timeoutMs/);
});


test('uses real Dash Express development shop and area coordinates in routing requests', async () => {
  const observed = [];
  const adapter = createOsrmRoutingAdapter({
    baseUrl: 'https://routing.example.test',
    fetchImpl: mockFetch(async url => {
      observed.push(url.pathname);
      return new Response(JSON.stringify({
        code: 'Ok',
        routes: [{ distance: 6800, duration: 900 }],
      }), { status: 200 });
    }),
  });

  await adapter.getDrivingRoute(testStores.aeCakes.point, testDeliveryAreas.tshino);
  await adapter.getDrivingRoute(testStores.aeFriedChicken.point, testDeliveryAreas.golgotha);

  assert.match(observed[0], /30\\.4058075,-23\\.1165225;30\\.3646088,-23\\.12931$/);
  assert.match(observed[1], /30\\.4591656,-22\\.9815477;30\\.45246,-22\\.96785$/);
});
