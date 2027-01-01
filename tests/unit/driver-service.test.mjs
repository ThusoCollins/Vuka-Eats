import assert from 'node:assert/strict';
import test from 'node:test';

import {
  acceptDriverDelivery,
  getDriverAccountAccess,
  getDriverWorkspace,
  setDriverAvailability,
  updateDriverDeliveryStatus,
  verifyDriverDeliveryPin,
} from '../../src/modules/drivers/driver-service.js';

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

test('driver workspace uses the existing workspace RPC', async () => {
  const workspace = { is_available: false, deliveries: [] };
  const fake = fakeClient(workspace);

  assert.deepEqual(await getDriverWorkspace(fake.client), workspace);
  assert.deepEqual(fake.calls, [['driver_get_workspace']]);
});

test('driver availability forwards the requested state', async () => {
  const fake = fakeClient(true);

  assert.equal(await setDriverAvailability(fake.client, true), true);
  assert.deepEqual(fake.calls, [['driver_set_availability', { p_is_available: true }]]);
});

test('driver delivery acceptance forwards the selected order', async () => {
  const fake = fakeClient(true);

  assert.equal(await acceptDriverDelivery(fake.client, 'order-1'), true);
  assert.deepEqual(fake.calls, [['driver_accept_delivery', { p_order_id: 'order-1' }]]);
});

test('driver PIN verification forwards the order and PIN', async () => {
  const fake = fakeClient(true);

  assert.equal(await verifyDriverDeliveryPin(fake.client, 'order-1', '123456'), true);
  assert.deepEqual(fake.calls, [[
    'driver_verify_delivery_pin',
    { p_order_id: 'order-1', p_pin: '123456' },
  ]]);
});

test('driver status updates preserve the optional note contract', async () => {
  const fake = fakeClient(true);

  await updateDriverDeliveryStatus(fake.client, 'order-1', 'picked_up');
  assert.deepEqual(fake.calls, [[
    'driver_update_delivery_status',
    { p_order_id: 'order-1', p_new_status: 'picked_up', p_note: null },
  ]]);
});

test('driver account access reads only the required role fields', async () => {
  const calls = [];
  const account = { role: 'driver', is_active: true };
  const client = {
    from(table) {
      calls.push(['from', table]);
      return {
        select(columns) {
          calls.push(['select', columns]);
          return {
            eq(column, value) {
              calls.push(['eq', column, value]);
              return {
                async single() {
                  calls.push(['single']);
                  return { data: account, error: null };
                },
              };
            },
          };
        },
      };
    },
  };

  assert.deepEqual(await getDriverAccountAccess(client, 'user-1'), account);
  assert.deepEqual(calls, [
    ['from', 'users'],
    ['select', 'role,is_active'],
    ['eq', 'id', 'user-1'],
    ['single'],
  ]);
});

test('driver service propagates Supabase errors', async () => {
  const error = new Error('Driver workspace request failed');
  const fake = fakeClient(null, error);

  await assert.rejects(getDriverWorkspace(fake.client), error);
});
