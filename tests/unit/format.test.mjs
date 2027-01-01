import assert from 'node:assert/strict';
import test from 'node:test';

import {
  escapeHtml,
  formatCurrencyFromCents,
  formatDateTime,
} from '../../src/shared/utilities/format.js';

test('escapeHtml encodes HTML-sensitive characters', () => {
  assert.equal(
    escapeHtml('<script title="x">&</script>'),
    '&lt;script title=&quot;x&quot;&gt;&amp;&lt;/script&gt;',
  );
});

test('escapeHtml safely handles nullish values', () => {
  assert.equal(escapeHtml(null), '');
  assert.equal(escapeHtml(undefined), '');
});

test('formatCurrencyFromCents formats South African rand values', () => {
  assert.equal(formatCurrencyFromCents(1234), 'R12.34');
  assert.equal(formatCurrencyFromCents(0), 'R0.00');
  assert.equal(formatCurrencyFromCents(null), 'R0.00');
});

test('formatDateTime returns a readable date for valid input', () => {
  const value = '2026-12-31T12:00:00.000Z';
  assert.equal(formatDateTime(value), new Date(value).toLocaleString());
});

test('formatDateTime handles invalid input', () => {
  assert.equal(formatDateTime('not-a-date'), 'Date unavailable');
});
