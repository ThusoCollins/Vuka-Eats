export function createAdminOperationsService(client) {
  return {
    listStoreServiceAreaRequests() {
      return client.rpc('admin_list_store_service_area_requests');
    },
    listDeliveryAreaNotifications() {
      return client.rpc('admin_get_delivery_area_notifications');
    },
    reviewStoreServiceArea(storeId, deliveryAreaFeeId, decision, reason) {
      return client.rpc('admin_review_store_service_area', {
        p_store_id: storeId,
        p_delivery_area_fee_id: deliveryAreaFeeId,
        p_decision: decision,
        p_reason: reason,
      });
    },
    listStoreDeliveryAreaConfigurationEvents(storeId) {
      return client.rpc('admin_list_store_delivery_area_configuration_events', {
        p_store_id: storeId,
      });
    },
    listStoreDeliveryRadiusSettings() {
      return client.rpc('admin_list_store_delivery_radius_settings');
    },
    updateStoreLocation(storeId, latitude, longitude, reason) {
      return client.rpc('admin_update_store_location', {
        p_store_id: storeId,
        p_latitude: latitude,
        p_longitude: longitude,
        p_reason: reason,
      });
    },
    updateStoreDeliveryRadius(storeId, radiusKm) {
      return client.rpc('admin_update_store_delivery_radius', {
        p_store_id: storeId,
        p_radius_km: radiusKm,
      });
    },
    setStoreDeliveryAreaExclusion(storeId, deliveryAreaFeeId, excluded, reason) {
      return client.rpc('admin_set_store_delivery_area_exclusion', {
        p_store_id: storeId,
        p_delivery_area_fee_id: deliveryAreaFeeId,
        p_excluded: excluded,
        p_reason: reason,
      });
    },
    listMerchantApplications() {
      return client.from('merchant_applications')
        .select('*')
        .order('submitted_at', { ascending: false });
    },
    reviewMerchantApplication(applicationId, decision, reviewNotes) {
      return client.rpc('review_merchant_application', {
        p_application_id: applicationId,
        p_decision: decision,
        p_review_notes: reviewNotes,
      });
    },
    markDeliveryAreaNotificationRead(notificationId) {
      return client.rpc('admin_mark_delivery_area_notification_read', {
        p_notification_id: notificationId,
      });
    },
    listDriverApplications() {
      return client.from('driver_applications')
        .select('*')
        .order('submitted_at', { ascending: false });
    },
    listDriverApplicantUsers(userIds) {
      return client.from('users')
        .select('id,full_name,email,phone')
        .in('id', userIds);
    },
    reviewDriverApplication(applicationId, decision, reviewNotes) {
      return client.rpc('admin_review_driver_application', {
        p_application_id: applicationId,
        p_decision: decision,
        p_review_notes: reviewNotes,
      });
    },
    listStoresForReview() {
      return client.rpc('admin_list_stores_for_review');
    },
    reviewStore(storeId, decision, reviewNotes) {
      return client.rpc('admin_review_store', {
        p_store_id: storeId,
        p_decision: decision,
        p_review_notes: reviewNotes,
      });
    },
    listDeliveryAreaFees() {
      return client.rpc('admin_list_delivery_area_fees');
    },
    saveDeliveryAreaFee(areaName, feeCents, isActive) {
      return client.rpc('admin_save_delivery_area_fee', {
        p_area_name: areaName,
        p_fee_cents: feeCents,
        p_is_active: isActive,
      });
    },
    updateDeliveryAreaCentre(deliveryAreaFeeId, latitude, longitude) {
      return client.rpc('admin_update_delivery_area_centre', {
        p_delivery_area_fee_id: deliveryAreaFeeId,
        p_latitude: latitude,
        p_longitude: longitude,
      });
    },
  };
}
