import assert from 'node:assert/strict';
import test from 'node:test';

import {
  haversineDistanceKm,
  isValidCoordinatePair,
  parseCoordinate,
  parseCoordinatePair,
} from '../../src/modules/locations/location-domain.js';

test('parses decimal degrees with dot and South African decimal comma', () => {
  assert.equal(parseCoordinate('-23.13179', 'latitude'), -23.13179);
  assert.equal(parseCoordinate('30,40592', 'longitude'), 30.40592);
});

test('parses decimal degrees with cardinal direction suffixes', () => {
  assert.equal(parseCoordinate('23,13179° S', 'latitude'), -23.13179);
  assert.equal(parseCoordinate('30,40592° E', 'longitude'), 30.40592);
  assert.equal(parseCoordinate('23.5 N', 'latitude'), 23.5);
  assert.equal(parseCoordinate('30.5 W', 'longitude'), -30.5);
});

test('parses degrees, minutes and seconds', () => {
  assert.equal(parseCoordinate('23° 7′ 54″ S', 'latitude'), -(23 + 7 / 60 + 54 / 3600));
});

test('rejects axis-direction mismatches and sign-direction conflicts', () => {
  assert.throws(() => parseCoordinate('23 N', 'longitude'), /Use E or W/);
  assert.throws(() => parseCoordinate('-23 N', 'latitude'), /sign conflicts/);
});

test('rejects missing, malformed and out-of-range coordinates', () => {
  assert.throws(() => parseCoordinate('', 'latitude'), /required/);
  assert.throws(() => parseCoordinate('not a coordinate', 'longitude'), /valid numeric/);
  assert.throws(() => parseCoordinate('91', 'latitude'), /between -90 and 90/);
  assert.throws(() => parseCoordinate('181', 'longitude'), /between -180 and 180/);
  assert.throws(() => parseCoordinate('12° 60′ S', 'latitude'), /minutes and seconds/);
});

test('normalises coordinate pairs as WGS84 decimal degrees', () => {
  assert.deepEqual(parseCoordinatePair('23,13179° S', '30,40592° E'), {
    latitude: -23.13179,
    longitude: 30.40592,
    crs: 'EPSG:4326',
  });
});

test('validates complete coordinate pairs without coercing absent values to zero', () => {
  assert.equal(isValidCoordinatePair({ latitude: -23.1, longitude: 30.4 }), true);
  assert.equal(isValidCoordinatePair({ latitude: null, longitude: 0 }), false);
  assert.equal(isValidCoordinatePair({ latitude: '', longitude: 0 }), false);
  assert.equal(isValidCoordinatePair({ latitude: true, longitude: 0 }), false);
  assert.equal(isValidCoordinatePair({ latitude: 0, longitude: 181 }), false);
});

test('calculates great-circle distance and labels it as a geometric estimate', () => {
  const distance = haversineDistanceKm(
    { latitude: 0, longitude: 0 },
    { latitude: 0, longitude: 1 },
  );
  assert.ok(Math.abs(distance - 111.195) < 0.01);
  assert.throws(() => haversineDistanceKm({ latitude: null, longitude: 0 }, { latitude: 0, longitude: 0 }), /Valid origin/);
});


test('uses the configured great-circle radius only as a serviceability guardrail', async () => {
  const { isWithinDeliveryRadius } = await import('../../src/modules/locations/location-domain.js');
  const origin = { latitude: -23.0, longitude: 30.0 };
  const nearby = { latitude: -23.05, longitude: 30.0 };
  const outside = { latitude: -23.2, longitude: 30.0 };
  assert.equal(isWithinDeliveryRadius(origin, nearby, 10), true);
  assert.equal(isWithinDeliveryRadius(origin, outside, 10), false);
  assert.throws(() => isWithinDeliveryRadius(origin, nearby, 0), /positive number/);
  assert.throws(() => isWithinDeliveryRadius(origin, nearby, Number.NaN), /positive number/);
});
