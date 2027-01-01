import assert from 'node:assert/strict';
import test from 'node:test';

import {
  getMyCustomerNotifications,
  getMyCustomerOrders,
  getMyCustomerProfile,
  isCustomerAccount,
  saveMyCustomerProfile,
} from '../../src/modules/customers/customer-account-service.js';

function fakeClient(data, error = null) {
  const calls = [];
  return {
    calls,
    client: {
      async rpc(name, parameters) {
        calls.push({ name, parameters });
        return { data, error };
      },
    },
  };
}

test('customer role verification returns a strict boolean', async () => {
  const allowed = fakeClient(true);
  const denied = fakeClient(false);

  assert.equal(await isCustomerAccount(allowed.client), true);
  assert.equal(await isCustomerAccount(denied.client), false);
  assert.deepEqual(allowed.calls, [{ name: 'is_customer_account', parameters: undefined }]);
});

test('customer profile service calls the existing profile RPC', async () => {
  const profile = { full_name: 'Customer', delivery_area: 'Test area' };
  const fake = fakeClient(profile);

  assert.deepEqual(await getMyCustomerProfile(fake.client), profile);
  assert.deepEqual(fake.calls, [{ name: 'get_my_customer_profile', parameters: undefined }]);
});

test('customer profile save forwards the supplied profile fields', async () => {
  const payload = {
    p_full_name: 'Customer',
    p_phone: '0000000000',
    p_address_line: 'Example address',
    p_gate_number: null,
    p_delivery_area: 'Example area',
    p_latitude: null,
    p_longitude: null,
  };
  const fake = fakeClient({ saved: true });

  assert.deepEqual(await saveMyCustomerProfile(fake.client, payload), { saved: true });
  assert.deepEqual(fake.calls, [{ name: 'save_my_customer_profile', parameters: payload }]);
});

test('customer order and notification services call their existing RPCs', async () => {
  const rows = [{ id: 'record-1' }];
  const fake = fakeClient(rows);

  assert.deepEqual(await getMyCustomerNotifications(fake.client), rows);
  assert.deepEqual(await getMyCustomerOrders(fake.client), rows);
  assert.deepEqual(fake.calls, [
    { name: 'get_my_customer_notifications', parameters: undefined },
    { name: 'get_my_customer_orders', parameters: undefined },
  ]);
});

test('customer service propagates Supabase RPC errors', async () => {
  const error = new Error('Database request failed');
  const fake = fakeClient(null, error);

  await assert.rejects(getMyCustomerOrders(fake.client), error);
});
