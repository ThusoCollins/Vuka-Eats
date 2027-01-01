/**
 * Server-side adapter for the HeiGIT-hosted openrouteservice Directions API.
 *
 * Keep the API key in Supabase Edge Function secrets. Never call this module
 * from the browser or include the key in client-visible configuration.
 */
function validPoint(point, name) {
  if (!point || !Number.isFinite(point.latitude) || !Number.isFinite(point.longitude)
      || Math.abs(point.latitude) > 90 || Math.abs(point.longitude) > 180) {
    throw new TypeError(`${name} must contain valid WGS84 latitude and longitude.`);
  }
}

export function createHeiGITRoutingAdapter({
  apiKey,
  baseUrl = 'https://api.heigit.org/openrouteservice/v2/directions/driving-car',
  fetchImpl = fetch,
  timeoutMs = 8000,
}) {
  if (typeof apiKey !== 'string' || !apiKey.trim()) {
    throw new TypeError('A server-side HeiGIT API key is required.');
  }
  if (typeof baseUrl !== 'string' || !baseUrl.trim()) {
    throw new TypeError('A HeiGIT directions endpoint is required.');
  }
  const endpoint = new URL(baseUrl);
  if ((endpoint.protocol !== 'https:' && endpoint.hostname !== 'localhost')
      || endpoint.username || endpoint.password || endpoint.search || endpoint.hash) {
    throw new TypeError('The HeiGIT routing endpoint must use HTTPS and contain no credentials or query string.');
  }
  if (!Number.isSafeInteger(timeoutMs) || timeoutMs < 1000 || timeoutMs > 30000) {
    throw new RangeError('timeoutMs must be between 1000 and 30000.');
  }

  return Object.freeze({
    provider: 'heigit-openrouteservice',
    async getDrivingRoute(origin, destination) {
      validPoint(origin, 'origin');
      validPoint(destination, 'destination');

      let response;
      try {
        response = await fetchImpl(endpoint, {
          method: 'POST',
          headers: {
            Accept: 'application/json',
            Authorization: apiKey.trim(),
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            coordinates: [
              [origin.longitude, origin.latitude],
              [destination.longitude, destination.latitude],
            ],
            instructions: false,
            geometry: false,
          }),
          signal: AbortSignal.timeout(timeoutMs),
        });
      } catch (error) {
        throw new Error('The HeiGIT routing service is temporarily unavailable.', { cause: error });
      }

      if (!response.ok) {
        throw new Error(`The HeiGIT routing service returned HTTP ${response.status}.`);
      }

      let payload;
      try {
        payload = await response.json();
      } catch (error) {
        throw new Error('The HeiGIT routing service returned invalid JSON.', { cause: error });
      }

      const summary = Array.isArray(payload?.routes)
        ? payload.routes[0]?.summary
        : payload?.features?.[0]?.properties?.summary;
      if (!summary || !Number.isFinite(summary.distance) || summary.distance <= 0
          || !Number.isFinite(summary.duration) || summary.duration <= 0) {
        throw new Error('HeiGIT did not return a valid driving route for these locations.');
      }

      return Object.freeze({
        provider: 'heigit-openrouteservice',
        distanceMeters: Math.ceil(summary.distance),
        durationSeconds: Math.ceil(summary.duration),
      });
    },
  });
}
