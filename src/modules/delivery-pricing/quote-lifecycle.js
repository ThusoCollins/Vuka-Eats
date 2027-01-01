/**
 * Server-side delivery quote lifecycle.
 *
 * Persist these records in the application database. Expose only the quote
 * presentation and an opaque quote id to the browser; never trust a quote
 * object or binding fingerprints submitted by the browser.
 */

const MAX_QUOTE_TTL_MS = 15 * 60 * 1000;

function requireNonEmptyString(value, field) {
  if (typeof value !== 'string' || value.trim() === '') {
    throw new TypeError(`${field} must be a non-empty string.`);
  }
  return value.trim();
}

function requireTimestamp(value, field) {
  if (!Number.isSafeInteger(value) || value < 0) {
    throw new TypeError(`${field} must be a non-negative integer timestamp.`);
  }
  return value;
}

function isValidQuoteSnapshot(quote, policyVersion) {
  if (!quote || typeof quote !== 'object'
      || quote.pricingPolicyVersion !== policyVersion
      || typeof quote.routeProvider !== 'string' || !quote.routeProvider.trim()
      || !Number.isSafeInteger(quote.routeDistanceMeters) || quote.routeDistanceMeters <= 0
      || !Number.isSafeInteger(quote.routeDurationSeconds) || quote.routeDurationSeconds <= 0) {
    return false;
  }
  const amounts = [quote.subtotalCents, quote.deliveryFeeCents, quote.serviceFeeCents, quote.totalCents];
  if (!amounts.every(value => Number.isSafeInteger(value) && value >= 0)) return false;
  return quote.totalCents === quote.subtotalCents + quote.deliveryFeeCents + quote.serviceFeeCents
    && Number.isSafeInteger(quote.totalCents);
}

export class DeliveryQuoteError extends Error {
  constructor(code, message) {
    super(message);
    this.name = 'DeliveryQuoteError';
    this.code = code;
  }
}

/**
 * Create the server-owned record to persist alongside the calculated quote.
 * Fingerprints must be generated server-side from canonicalised inputs.
 */
export function createDeliveryQuoteRecord({
  quoteId,
  storeId,
  destinationFingerprint,
  basketFingerprint,
  pricingPolicyVersion,
  quote,
  issuedAtMs = Date.now(),
  ttlMs = 5 * 60 * 1000,
}) {
  const id = requireNonEmptyString(quoteId, 'quoteId');
  const store = requireNonEmptyString(storeId, 'storeId');
  const destination = requireNonEmptyString(destinationFingerprint, 'destinationFingerprint');
  const basket = requireNonEmptyString(basketFingerprint, 'basketFingerprint');
  const policy = requireNonEmptyString(pricingPolicyVersion, 'pricingPolicyVersion');
  const issued = requireTimestamp(issuedAtMs, 'issuedAtMs');

  if (!Number.isSafeInteger(ttlMs) || ttlMs <= 0 || ttlMs > MAX_QUOTE_TTL_MS) {
    throw new RangeError(`ttlMs must be between 1 and ${MAX_QUOTE_TTL_MS}.`);
  }
  if (!isValidQuoteSnapshot(quote, policy)) {
    throw new TypeError('A valid server-calculated quote using the selected pricing policy is required.');
  }

  const expiresAtMs = issued + ttlMs;
  if (!Number.isSafeInteger(expiresAtMs)) {
    throw new RangeError('Quote expiry exceeds the safe timestamp range.');
  }

  return Object.freeze({
    quoteId: id,
    storeId: store,
    destinationFingerprint: destination,
    basketFingerprint: basket,
    pricingPolicyVersion: policy,
    issuedAtMs: issued,
    expiresAtMs,
    quote: Object.freeze({ ...quote }),
  });
}

/**
 * Validate a persisted quote against fresh server-derived checkout context.
 * Returns the stored quote only when every binding still matches.
 */
export function getUsableDeliveryQuote(record, {
  storeId,
  destinationFingerprint,
  basketFingerprint,
  pricingPolicyVersion,
  nowMs = Date.now(),
}) {
  if (!record || typeof record !== 'object') {
    throw new DeliveryQuoteError('QUOTE_NOT_FOUND', 'The delivery quote could not be found.');
  }

  const now = requireTimestamp(nowMs, 'nowMs');
  if (!Number.isSafeInteger(record.issuedAtMs)
      || !Number.isSafeInteger(record.expiresAtMs)
      || record.expiresAtMs <= record.issuedAtMs
      || record.expiresAtMs - record.issuedAtMs > MAX_QUOTE_TTL_MS) {
    throw new DeliveryQuoteError('QUOTE_INVALID', 'The stored delivery quote has invalid timestamps.');
  }
  if (now < record.issuedAtMs) {
    throw new DeliveryQuoteError('QUOTE_NOT_ACTIVE', 'The delivery quote is not active yet.');
  }
  if (now >= record.expiresAtMs) {
    throw new DeliveryQuoteError('QUOTE_EXPIRED', 'The delivery quote has expired. Request a new quote.');
  }
  if (record.storeId !== storeId
      || record.destinationFingerprint !== destinationFingerprint
      || record.basketFingerprint !== basketFingerprint
      || record.pricingPolicyVersion !== pricingPolicyVersion) {
    throw new DeliveryQuoteError(
      'QUOTE_CONTEXT_CHANGED',
      'The store, delivery destination, basket or pricing policy changed. Request a new quote.',
    );
  }
  if (!isValidQuoteSnapshot(record.quote, record.pricingPolicyVersion)) {
    throw new DeliveryQuoteError('QUOTE_INVALID', 'The stored delivery quote is invalid.');
  }

  return record.quote;
}

export const DELIVERY_QUOTE_MAX_TTL_MS = MAX_QUOTE_TTL_MS;
