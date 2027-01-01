export const PAYMENT_METHODS = Object.freeze([
  'card',
  'capitec_pay',
  'instant_eft',
  'manual_eft',
]);

export const PAYMENT_STATES = Object.freeze([
  'initiated',
  'pending',
  'authorized',
  'captured',
  'failed',
  'cancelled',
  'expired',
  'voided',
  'partially_refunded',
  'refunded',
  'disputed',
]);

const methodSet = new Set(PAYMENT_METHODS);
const stateSet = new Set(PAYMENT_STATES);

const transitions = Object.freeze({
  initiated: ['pending', 'authorized', 'captured', 'failed', 'cancelled', 'expired'],
  pending: ['authorized', 'captured', 'failed', 'cancelled', 'expired'],
  authorized: ['captured', 'failed', 'cancelled', 'voided'],
  captured: ['partially_refunded', 'refunded', 'disputed'],
  partially_refunded: ['refunded', 'disputed'],
  disputed: ['captured', 'partially_refunded', 'refunded'],
  failed: [],
  cancelled: [],
  expired: [],
  voided: [],
  refunded: [],
});

function requireNonEmptyString(value, field) {
  if (typeof value !== 'string' || value.trim() === '') {
    throw new TypeError(`${field} is required.`);
  }
  return value.trim();
}

export function normalizePaymentMethod(value) {
  const method = requireNonEmptyString(value, 'Payment method').toLowerCase();
  if (!methodSet.has(method)) {
    throw new TypeError(`Unsupported payment method: ${method}.`);
  }
  return method;
}

export function assertProviderSupportsMethod(provider, methodValue) {
  const method = normalizePaymentMethod(methodValue);
  if (!provider || provider.enabled === false
      || !Array.isArray(provider.supportedMethods)
      || !provider.supportedMethods.includes(method)) {
    throw new Error(`The selected payment provider does not support ${method}.`);
  }
  return method;
}

/**
 * Validate the integration boundary before registering a provider adapter.
 * Provider implementations must verify webhook authenticity themselves.
 */
export function assertPaymentProviderAdapter(adapter) {
  const id = requireNonEmptyString(adapter?.id, 'Payment provider ID').toLowerCase();
  if (!/^[a-z0-9][a-z0-9_-]{1,49}$/.test(id)) {
    throw new TypeError('Payment provider ID must be a stable lowercase identifier.');
  }
  if (!Array.isArray(adapter.supportedMethods) || adapter.supportedMethods.length === 0) {
    throw new TypeError('A payment provider must declare its supported payment methods.');
  }

  const methods = adapter.supportedMethods.map(normalizePaymentMethod);
  if (new Set(methods).size !== methods.length) {
    throw new TypeError('A payment provider cannot declare a payment method more than once.');
  }

  for (const operation of ['createPayment', 'verifyWebhook', 'fetchPayment']) {
    if (typeof adapter[operation] !== 'function') {
      throw new TypeError(`Payment provider ${id} must implement ${operation}().`);
    }
  }

  const capabilities = adapter.capabilities;
  if (!capabilities || typeof capabilities !== 'object') {
    throw new TypeError('A payment provider must declare its capabilities.');
  }
  for (const capability of [
    'supportsRefunds',
    'supportsPartialRefunds',
    'supportsMarketplaceSplit',
  ]) {
    if (typeof capabilities[capability] !== 'boolean') {
      throw new TypeError(`Payment provider capability ${capability} must be explicitly declared.`);
    }
  }
  if (capabilities.supportsPartialRefunds && !capabilities.supportsRefunds) {
    throw new TypeError('Partial refunds require refund support.');
  }
  if (capabilities.supportsRefunds && typeof adapter.refundPayment !== 'function') {
    throw new TypeError('A provider declaring refund support must implement refundPayment().');
  }

  return Object.freeze({
    ...adapter,
    id,
    supportedMethods: Object.freeze(methods),
    capabilities: Object.freeze({ ...capabilities }),
  });
}

/**
 * Convert a provider's verified event into a strict, provider-neutral shape.
 * Call this only after the adapter has authenticated the original webhook.
 */
export function normalizeVerifiedProviderEvent(event) {
  const normalized = {
    eventId: requireNonEmptyString(event?.eventId, 'Provider event ID'),
    providerReference: requireNonEmptyString(event?.providerReference, 'Provider payment reference'),
    amountCents: event?.amountCents,
    currency: requireNonEmptyString(event?.currency, 'Payment currency').toUpperCase(),
    state: requireNonEmptyString(event?.state, 'Payment state').toLowerCase(),
  };

  if (!Number.isSafeInteger(normalized.amountCents) || normalized.amountCents < 0) {
    throw new TypeError('Provider event amount must be a non-negative integer in cents.');
  }
  if (!/^[A-Z]{3}$/.test(normalized.currency)) {
    throw new TypeError('Provider event currency must be a three-letter ISO currency code.');
  }
  if (!stateSet.has(normalized.state)) {
    throw new TypeError(`Unsupported provider payment state: ${normalized.state}.`);
  }

  return Object.freeze(normalized);
}

export function assertProviderEventMatchesPayment(event, payment) {
  const normalized = normalizeVerifiedProviderEvent(event);
  if (!payment
      || normalized.providerReference !== payment.providerReference
      || normalized.amountCents !== payment.amountCents
      || normalized.currency !== String(payment.currency || '').toUpperCase()) {
    throw new Error('The verified provider event does not match the expected payment.');
  }
  return normalized;
}

/**
 * Returns false for an idempotent repeat of the current state and throws for
 * an invalid or regressive transition.
 */
export function canTransitionPaymentState(currentValue, nextValue) {
  const current = requireNonEmptyString(currentValue, 'Current payment state').toLowerCase();
  const next = requireNonEmptyString(nextValue, 'Next payment state').toLowerCase();
  if (!stateSet.has(current) || !stateSet.has(next)) {
    throw new TypeError('Unknown payment state.');
  }
  if (current === next) return false;
  return transitions[current].includes(next);
}

export function assertPaymentStateTransition(current, next) {
  if (!canTransitionPaymentState(current, next)) {
    throw new Error(`Invalid payment state transition: ${current} -> ${next}.`);
  }
  return next.toLowerCase();
}
