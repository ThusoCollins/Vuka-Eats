import assert from 'node:assert/strict';
import test from 'node:test';

import {
  cancelCustomerOrder,
  getCustomerOrderStatus,
} from '../../src/modules/orders/order-tracking-service.js';

function fakeClient(data, error = null) {
  const calls = [];
  return {
    calls,
    client: {
      async rpc(...argumentsList) {
        calls.push(argumentsList);
        return { data, error };
      },
    },
  };
}

test('order tracking reads status using the supplied private token', async () => {
  const status = { order_number: 1234, status: 'preparing' };
  const fake = fakeClient(status);

  assert.deepEqual(await getCustomerOrderStatus(fake.client, 'tracking-token'), status);
  assert.deepEqual(fake.calls, [[
    'get_customer_order_status',
    { p_tracking_token: 'tracking-token' },
  ]]);
});

test('order cancellation forwards the tracking token and reason', async () => {
  const fake = fakeClient({ success: true });

  assert.deepEqual(
    await cancelCustomerOrder(fake.client, 'tracking-token', 'Customer request'),
    { success: true },
  );
  assert.deepEqual(fake.calls, [[
    'cancel_customer_order',
    { p_tracking_token: 'tracking-token', p_reason: 'Customer request' },
  ]]);
});

test('order cancellation sends null when no reason is provided', async () => {
  const fake = fakeClient({ success: true });

  await cancelCustomerOrder(fake.client, 'tracking-token');
  assert.deepEqual(fake.calls, [[
    'cancel_customer_order',
    { p_tracking_token: 'tracking-token', p_reason: null },
  ]]);
});

test('order tracking service propagates Supabase RPC errors', async () => {
  const error = new Error('Tracking request failed');
  const fake = fakeClient(null, error);

  await assert.rejects(getCustomerOrderStatus(fake.client, 'tracking-token'), error);
});
