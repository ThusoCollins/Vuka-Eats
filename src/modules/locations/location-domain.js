const CARDINAL_PATTERN = /([NSEW])\s*$/i;
const DMS_PATTERN = /^\s*([+-]?\d+(?:[.,]\d+)?)\s*°(?:\s*(\d+(?:[.,]\d+)?)\s*(?:['′’])?)?(?:\s*(\d+(?:[.,]\d+)?)\s*(?:["″”])?)?\s*$/;

function decimalNumber(value) {
  const normalised = String(value).trim().replace(/−/g, '-').replace(',', '.');
  if (!/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$/.test(normalised)) {
    throw new TypeError('Enter a valid numeric coordinate.');
  }
  const number = Number(normalised);
  if (!Number.isFinite(number)) throw new TypeError('Enter a finite coordinate.');
  return number;
}

/**
 * Parse one WGS84 coordinate. Supports decimal degrees and DMS values such as
 * "23,13179° S". A comma is treated as a decimal separator only when no dot
 * is present. The axis controls the allowed cardinal suffix and range.
 */
export function parseCoordinate(value, axis) {
  if (axis !== 'latitude' && axis !== 'longitude') {
    throw new TypeError('Coordinate axis must be latitude or longitude.');
  }
  if (value === null || value === undefined || String(value).trim() === '') {
    throw new TypeError('Both latitude and longitude are required.');
  }

  const limit = axis === 'latitude' ? 90 : 180;
  const allowedDirections = axis === 'latitude' ? ['N', 'S'] : ['E', 'W'];

  if (typeof value === 'number') {
    if (!Number.isFinite(value) || Math.abs(value) > limit) {
      throw new RangeError(`${axis} must be between ${-limit} and ${limit} degrees.`);
    }
    return value;
  }

  let input = String(value).trim().replace(/−/g, '-');
  const directionMatch = input.match(CARDINAL_PATTERN);
  const direction = directionMatch ? directionMatch[1].toUpperCase() : null;
  if (direction && !allowedDirections.includes(direction)) {
    throw new TypeError(`Use ${allowedDirections.join(' or ')} for ${axis}.`);
  }
  if (direction) input = input.slice(0, directionMatch.index).trim();

  const dms = input.match(DMS_PATTERN);
  let result;
  if (dms) {
    const degrees = decimalNumber(dms[1]);
    const minutes = dms[2] === undefined ? 0 : decimalNumber(dms[2]);
    const seconds = dms[3] === undefined ? 0 : decimalNumber(dms[3]);
    if (minutes < 0 || minutes >= 60 || seconds < 0 || seconds >= 60) {
      throw new RangeError('DMS minutes and seconds must be at least 0 and less than 60.');
    }
    if (Math.abs(degrees) > limit || (Math.abs(degrees) === limit && (minutes > 0 || seconds > 0))) {
      throw new RangeError(`${axis} is outside the WGS84 range.`);
    }
    const sign = degrees < 0 ? -1 : 1;
    result = sign * (Math.abs(degrees) + minutes / 60 + seconds / 3600);
  } else {
    result = decimalNumber(input);
  }

  if (direction) {
    const directionSign = direction === 'S' || direction === 'W' ? -1 : 1;
    if (result !== 0 && Math.sign(result) !== directionSign && input.startsWith('-')) {
      throw new TypeError('The coordinate sign conflicts with its cardinal direction.');
    }
    result = Math.abs(result) * directionSign;
  }

  if (Math.abs(result) > limit) {
    throw new RangeError(`${axis} must be between ${-limit} and ${limit} degrees.`);
  }
  return result;
}

export function parseCoordinatePair(latitude, longitude) {
  return Object.freeze({
    latitude: parseCoordinate(latitude, 'latitude'),
    longitude: parseCoordinate(longitude, 'longitude'),
    crs: 'EPSG:4326',
  });
}

export function isValidCoordinatePair(point) {
  if (!point || point.latitude === null || point.latitude === undefined
      || point.longitude === null || point.longitude === undefined
      || !['number', 'string'].includes(typeof point.latitude)
      || !['number', 'string'].includes(typeof point.longitude)
      || String(point.latitude).trim() === '' || String(point.longitude).trim() === '') return false;
  return Number.isFinite(Number(point.latitude))
    && Number.isFinite(Number(point.longitude))
    && Number(point.latitude) >= -90 && Number(point.latitude) <= 90
    && Number(point.longitude) >= -180 && Number(point.longitude) <= 180;
}

/**
 * Great-circle distance for diagnostics and coarse guardrails only.
 * It is not a road-distance/ETA calculation or a service-zone test.
 */
export function haversineDistanceKm(origin, destination) {
  if (!isValidCoordinatePair(origin) || !isValidCoordinatePair(destination)) {
    throw new TypeError('Valid origin and destination coordinates are required.');
  }
  const radians = degrees => degrees * Math.PI / 180;
  const lat1 = radians(Number(origin.latitude));
  const lat2 = radians(Number(destination.latitude));
  const deltaLat = lat2 - lat1;
  const deltaLng = radians(Number(destination.longitude) - Number(origin.longitude));
  const a = Math.sin(deltaLat / 2) ** 2
    + Math.cos(lat1) * Math.cos(lat2) * Math.sin(deltaLng / 2) ** 2;
  return 6371.0088 * 2 * Math.asin(Math.sqrt(Math.min(1, a)));
}


/**
 * Store serviceability guardrail using the configured great-circle radius.
 * This is a coverage check only; delivery pricing and ETA always use a
 * server-routed road distance.
 */
export function isWithinDeliveryRadius(origin, destination, radiusKm) {
  if (!Number.isFinite(radiusKm) || radiusKm <= 0) {
    throw new RangeError('The store delivery radius must be a positive number of kilometres.');
  }
  return haversineDistanceKm(origin, destination) <= radiusKm;
}
