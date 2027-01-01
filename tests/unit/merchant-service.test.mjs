import assert from 'node:assert/strict';
import test from 'node:test';

import { createMerchantService } from '../../src/modules/merchants/merchant-service.js';

function queryBuilder(result, calls) {
  const builder = {};
  for (const method of ['select', 'eq', 'in', 'order', 'limit', 'update', 'insert', 'delete', 'single']) {
    builder[method] = (...args) => {
      calls.push([method, ...args]);
      return method === 'single' ? Promise.resolve(result) : builder;
    };
  }
  builder.then = (resolve, reject) => Promise.resolve(result).then(resolve, reject);
  return builder;
}

function fakeClient({ data = null, error = null, count = null } = {}) {
  const calls = [];
  const result = { data, error, count };
  const client = {
    calls,
    from(table) {
      calls.push(['from', table]);
      return queryBuilder(result, calls);
    },
    rpc(name, parameters) {
      calls.push(['rpc', name, parameters]);
      return Promise.resolve(result);
    },
    storage: {
      from(bucket) {
        calls.push(['storage.from', bucket]);
        return {
          async upload(path, file, options) {
            calls.push(['upload', path, file, options]);
            return result;
          },
          getPublicUrl(path) {
            calls.push(['getPublicUrl', path]);
            return { data: { publicUrl: 'https://storage.example/' + path } };
          },
        };
      },
    },
  };
  return client;
}

test('merchant role and store discovery use existing table contracts', async () => {
  const account = fakeClient({ data: { role: 'merchant_owner', is_active: true } });
  assert.deepEqual(await createMerchantService(account).getUserAccount('user-1'), { role: 'merchant_owner', is_active: true });
  assert.deepEqual(account.calls, [
    ['from', 'users'],
    ['select', 'role,is_active'],
    ['eq', 'id', 'user-1'],
    ['single'],
  ]);

  const merchants = fakeClient({ data: [
    { id: 'm1', verification_status: 'approved' },
    { id: 'm2', verification_status: 'pending' },
  ] });
  assert.deepEqual(await createMerchantService(merchants).getApprovedMerchantAccounts('user-1'), [
    { id: 'm1', verification_status: 'approved' },
  ]);

  const stores = fakeClient({ data: [{ id: 's1' }] });
  assert.deepEqual(await createMerchantService(stores).getStores(['m1']), [{ id: 's1' }]);
  assert.deepEqual(stores.calls, [
    ['from', 'stores'],
    ['select', 'id,merchant_id,name,description,category,address,latitude,longitude,phone,is_open,is_published,publication_review_status,publication_review_notes'],
    ['in', 'merchant_id', ['m1']],
    ['order', 'created_at', { ascending: true }],
  ]);
});

test('merchant account eligibility and operational RPC contracts are preserved', async () => {
  const client = fakeClient({ data: true });
  const service = createMerchantService(client);
  assert.equal(await service.isAccountTypeAvailable(), true);
  await service.requestServiceArea('store-1', 'area-1');
  await service.suspendServiceArea('store-1', 'area-1', 'Temporary closure');
  await service.updateStoreLocation('store-1', -23.1, 30.4);
  await service.updateOrderStatus('order-1', 'accepted');

  assert.deepEqual(client.calls, [
    ['rpc', 'account_type_available', { p_requested_type: 'merchant' }],
    ['rpc', 'merchant_request_service_area', { p_store_id: 'store-1', p_delivery_area_fee_id: 'area-1' }],
    ['rpc', 'merchant_suspend_service_area', { p_store_id: 'store-1', p_delivery_area_fee_id: 'area-1', p_reason: 'Temporary closure' }],
    ['rpc', 'merchant_update_store_location', { p_store_id: 'store-1', p_latitude: -23.1, p_longitude: 30.4 }],
    ['rpc', 'merchant_update_order_status', { p_order_id: 'order-1', p_new_status: 'accepted', p_note: null }],
  ]);
});

test('merchant product and order reads use store-scoped queries', async () => {
  const client = fakeClient({ data: [{ id: 'p1' }] });
  const service = createMerchantService(client);
  assert.deepEqual(await service.getStoreProducts('store-1'), [{ id: 'p1' }]);
  assert.deepEqual(await service.getStoreOrders('store-1'), [{ id: 'p1' }]);
  assert.deepEqual(client.calls, [
    ['from', 'products'],
    ['select', 'id,name,description,category_id,price_cents,image_url,is_available,stock_quantity'],
    ['eq', 'store_id', 'store-1'],
    ['order', 'created_at', { ascending: false }],
    ['rpc', 'merchant_get_store_orders', { p_store_id: 'store-1' }],
  ]);
});

test('merchant service propagates Supabase errors', async () => {
  const error = new Error('Merchant request failed');
  const client = fakeClient({ error });
  await assert.rejects(createMerchantService(client).getStoreOrders('store-1'), error);
  await assert.rejects(createMerchantService(client).getUserAccount('user-1'), error);
});

test('merchant onboarding reads applications and store limits using existing queries', async () => {
  const merchants = fakeClient({ data: [
    { id: 'm1', verification_status: 'approved' },
    { id: 'm2', verification_status: 'pending' },
  ] });
  const service = createMerchantService(merchants);
  assert.deepEqual(await service.getMerchantApplications('user-1'), [
    { id: 'm1', verification_status: 'approved' },
    { id: 'm2', verification_status: 'pending' },
  ]);
  assert.deepEqual(merchants.calls, [
    ['from', 'merchants'],
    ['select', 'id,verification_status'],
    ['eq', 'owner_user_id', 'user-1'],
  ]);

  const stores = fakeClient({ count: 2 });
  assert.equal(await createMerchantService(stores).getOwnedStoreCount(['m1', 'm2']), 2);
  assert.deepEqual(stores.calls, [
    ['from', 'stores'],
    ['select', 'id', { count: 'exact', head: true }],
    ['in', 'merchant_id', ['m1', 'm2']],
  ]);
});

test('merchant onboarding loads only the latest pending application and submits through the service', async () => {
  const application = { id: 'app-1', business_name: 'Test Foods' };
  const pending = fakeClient({ data: [application] });
  assert.deepEqual(
    await createMerchantService(pending).getPendingMerchantApplication('user-1'),
    application,
  );
  assert.deepEqual(pending.calls, [
    ['from', 'merchant_applications'],
    ['select', 'id,business_name,application_status,review_notes,submitted_at,merchant_id,store_id'],
    ['eq', 'user_id', 'user-1'],
    ['in', 'application_status', ['pending', 'under_review']],
    ['order', 'submitted_at', { ascending: false }],
    ['limit', 1],
  ]);

  const submitted = fakeClient({ data: null });
  const payload = { user_id: 'user-1', business_name: 'Test Foods' };
  await createMerchantService(submitted).submitMerchantApplication(payload);
  assert.deepEqual(submitted.calls, [
    ['from', 'merchant_applications'],
    ['insert', payload],
  ]);
});
