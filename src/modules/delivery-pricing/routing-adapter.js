/**
 * Server-side adapter for OSRM-compatible road-routing services.
 *
 * Configure the endpoint on the server only. Never call this module from the
 * browser and never use a public demo routing server as a production backend.
 */
function validPoint(point, name) {
  if (!point || !Number.isFinite(point.latitude) || !Number.isFinite(point.longitude)
      || Math.abs(point.latitude) > 90 || Math.abs(point.longitude) > 180) {
    throw new TypeError(`${name} must contain valid WGS84 latitude and longitude.`);
  }
}

export function createOsrmRoutingAdapter({
  baseUrl,
  fetchImpl = fetch,
  timeoutMs = 8000,
}) {
  if (typeof baseUrl !== 'string' || !baseUrl.trim()) {
    throw new TypeError('A server-side routing endpoint is required.');
  }
  const endpoint = new URL(baseUrl);
  if (endpoint.protocol !== 'https:' && endpoint.hostname !== 'localhost') {
    throw new TypeError('The routing endpoint must use HTTPS.');
  }
  if (!Number.isSafeInteger(timeoutMs) || timeoutMs < 1000 || timeoutMs > 30000) {
    throw new RangeError('timeoutMs must be between 1000 and 30000.');
  }

  return Object.freeze({
    provider: 'osrm-compatible',
    async getDrivingRoute(origin, destination) {
      validPoint(origin, 'origin');
      validPoint(destination, 'destination');

      const url = new URL(
        `/route/v1/driving/${origin.longitude},${origin.latitude};${destination.longitude},${destination.latitude}`,
        endpoint,
      );
      url.searchParams.set('overview', 'false');
      url.searchParams.set('steps', 'false');
      url.searchParams.set('alternatives', 'false');

      let response;
      try {
        response = await fetchImpl(url, {
          method: 'GET',
          headers: { Accept: 'application/json' },
          signal: AbortSignal.timeout(timeoutMs),
        });
      } catch (error) {
        throw new Error('The routing service is temporarily unavailable.', { cause: error });
      }

      if (!response.ok) {
        throw new Error(`The routing service returned HTTP ${response.status}.`);
      }

      let payload;
      try {
        payload = await response.json();
      } catch (error) {
        throw new Error('The routing service returned invalid JSON.', { cause: error });
      }

      const route = payload?.code === 'Ok' && Array.isArray(payload.routes)
        ? payload.routes[0]
        : null;
      if (!route || !Number.isFinite(route.distance) || route.distance <= 0
          || !Number.isFinite(route.duration) || route.duration <= 0) {
        throw new Error('No valid driving route is available for these locations.');
      }

      return Object.freeze({
        provider: 'osrm-compatible',
        distanceMeters: Math.ceil(route.distance),
        durationSeconds: Math.ceil(route.duration),
      });
    },
  });
}
