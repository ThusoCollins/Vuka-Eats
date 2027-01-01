import assert from 'node:assert/strict';
import test from 'node:test';

import { createAdminOperationsService } from '../../src/modules/administration/admin-operations-service.js';

function fakeClient() {
  const calls = [];
  const builder = {};
  for (const method of ['select', 'order', 'in']) {
    builder[method] = (...args) => {
      calls.push([method, ...args]);
      return builder;
    };
  }
  builder.then = (resolve, reject) => Promise.resolve({ data: [], error: null }).then(resolve, reject);
  return {
    calls,
    from(table) {
      calls.push(['from', table]);
      return builder;
    },
    rpc(name, parameters) {
      calls.push(['rpc', name, parameters]);
      return Promise.resolve({ data: [], error: null });
    },
  };
}

test('merchant application and delivery-area administration preserve RPC/query contracts', async () => {
  const client = fakeClient();
  const service = createAdminOperationsService(client);

  await service.listStoreServiceAreaRequests();
  await service.listDeliveryAreaNotifications();
  await service.reviewStoreServiceArea('store-1', 'area-1', 'approve', null);
  await service.listStoreDeliveryAreaConfigurationEvents('store-1');
  await service.listStoreDeliveryRadiusSettings();
  await service.updateStoreLocation('store-1', -23.1, 30.4, 'Admin update');
  await service.updateStoreDeliveryRadius('store-1', 10);
  await service.setStoreDeliveryAreaExclusion('store-1', 'area-1', true, 'Outside service policy');
  await service.listMerchantApplications();
  await service.reviewMerchantApplication('application-1', 'approved', null);
  await service.markDeliveryAreaNotificationRead('notification-1');

  assert.deepEqual(client.calls, [
    ['rpc', 'admin_list_store_service_area_requests', undefined],
    ['rpc', 'admin_get_delivery_area_notifications', undefined],
    ['rpc', 'admin_review_store_service_area', {
      p_store_id: 'store-1', p_delivery_area_fee_id: 'area-1', p_decision: 'approve', p_reason: null,
    }],
    ['rpc', 'admin_list_store_delivery_area_configuration_events', { p_store_id: 'store-1' }],
    ['rpc', 'admin_list_store_delivery_radius_settings', undefined],
    ['rpc', 'admin_update_store_location', {
      p_store_id: 'store-1', p_latitude: -23.1, p_longitude: 30.4, p_reason: 'Admin update',
    }],
    ['rpc', 'admin_update_store_delivery_radius', { p_store_id: 'store-1', p_radius_km: 10 }],
    ['rpc', 'admin_set_store_delivery_area_exclusion', {
      p_store_id: 'store-1', p_delivery_area_fee_id: 'area-1', p_excluded: true, p_reason: 'Outside service policy',
    }],
    ['from', 'merchant_applications'],
    ['select', '*'],
    ['order', 'submitted_at', { ascending: false }],
    ['rpc', 'review_merchant_application', {
      p_application_id: 'application-1', p_decision: 'approved', p_review_notes: null,
    }],
    ['rpc', 'admin_mark_delivery_area_notification_read', { p_notification_id: 'notification-1' }],
  ]);
});

test('driver and store review preserve query and decision RPC contracts', async () => {
  const client = fakeClient();
  const service = createAdminOperationsService(client);

  await service.listDriverApplications();
  await service.listDriverApplicantUsers(['user-1', 'user-2']);
  await service.reviewDriverApplication('driver-app-1', 'rejected', 'Incomplete documents');
  await service.listStoresForReview();
  await service.reviewStore('store-1', 'changes_requested', 'Update menu photos');

  assert.deepEqual(client.calls, [
    ['from', 'driver_applications'],
    ['select', '*'],
    ['order', 'submitted_at', { ascending: false }],
    ['from', 'users'],
    ['select', 'id,full_name,email,phone'],
    ['in', 'id', ['user-1', 'user-2']],
    ['rpc', 'admin_review_driver_application', {
      p_application_id: 'driver-app-1', p_decision: 'rejected', p_review_notes: 'Incomplete documents',
    }],
    ['rpc', 'admin_list_stores_for_review', undefined],
    ['rpc', 'admin_review_store', {
      p_store_id: 'store-1', p_decision: 'changes_requested', p_review_notes: 'Update menu photos',
    }],
  ]);
});

test('delivery-area catalogue preserves fee and map-centre RPC contracts', async () => {
  const client = fakeClient();
  const service = createAdminOperationsService(client);

  await service.listDeliveryAreaFees();
  await service.saveDeliveryAreaFee('Test area', 2500, true);
  await service.updateDeliveryAreaCentre('area-1', -23.1, 30.4);

  assert.deepEqual(client.calls, [
    ['rpc', 'admin_list_delivery_area_fees', undefined],
    ['rpc', 'admin_save_delivery_area_fee', {
      p_area_name: 'Test area', p_fee_cents: 2500, p_is_active: true,
    }],
    ['rpc', 'admin_update_delivery_area_centre', {
      p_delivery_area_fee_id: 'area-1', p_latitude: -23.1, p_longitude: 30.4,
    }],
  ]);
});
