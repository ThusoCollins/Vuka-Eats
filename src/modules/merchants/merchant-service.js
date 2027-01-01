function unwrap(result) {
  if (result.error) throw result.error;
  return result.data;
}

export function createMerchantService(client) {
  return {
    async getUserAccount(userId) {
      return unwrap(await client.from('users')
        .select('role,is_active')
        .eq('id', userId)
        .single());
    },

    async isAccountTypeAvailable(requestedType = 'merchant') {
      return unwrap(await client.rpc('account_type_available', {
        p_requested_type: requestedType,
      }));
    },

    async getApprovedMerchantAccounts(userId) {
      const rows = unwrap(await client.from('merchants')
        .select('id,trading_name,verification_status')
        .eq('owner_user_id', userId));
      return (rows || []).filter((merchant) => merchant.verification_status === 'approved');
    },

    async getStores(merchantIds) {
      return unwrap(await client.from('stores')
        .select('id,merchant_id,name,description,category,address,latitude,longitude,phone,is_open,is_published,publication_review_status,publication_review_notes')
        .in('merchant_id', merchantIds)
        .order('created_at', { ascending: true })) || [];
    },

    async getProductCategories() {
      return unwrap(await client.from('product_categories')
        .select('id,name')
        .order('name')) || [];
    },

    async getStoreProducts(storeId) {
      return unwrap(await client.from('products')
        .select('id,name,description,category_id,price_cents,image_url,is_available,stock_quantity')
        .eq('store_id', storeId)
        .order('created_at', { ascending: false })) || [];
    },

    async uploadProductImage(userId, storeId, file) {
      const extension = file.type === 'image/png' ? 'png' : file.type === 'image/webp' ? 'webp' : 'jpg';
      const path = userId + '/' + storeId + '/' + crypto.randomUUID() + '.' + extension;
      unwrap(await client.storage.from('merchant-product-images').upload(path, file, {
        contentType: file.type,
        upsert: false,
      }));
      return client.storage.from('merchant-product-images').getPublicUrl(path).data.publicUrl;
    },

    async saveProduct(productId, payload, storeId) {
      const result = productId
        ? await client.from('products').update(payload).eq('id', productId).eq('store_id', storeId)
        : await client.from('products').insert(payload);
      unwrap(result);
    },

    async setProductAvailability(productId, storeId, isAvailable) {
      unwrap(await client.from('products').update({ is_available: isAvailable })
        .eq('id', productId)
        .eq('store_id', storeId));
    },

    async deleteProduct(productId, storeId) {
      unwrap(await client.from('products').delete()
        .eq('id', productId)
        .eq('store_id', storeId));
    },

    async getStoreServiceAreas(storeId) {
      return unwrap(await client.rpc('merchant_get_store_service_areas', {
        p_store_id: storeId,
      }));
    },

    async requestServiceArea(storeId, deliveryAreaFeeId) {
      unwrap(await client.rpc('merchant_request_service_area', {
        p_store_id: storeId,
        p_delivery_area_fee_id: deliveryAreaFeeId,
      }));
    },

    async suspendServiceArea(storeId, deliveryAreaFeeId, reason) {
      unwrap(await client.rpc('merchant_suspend_service_area', {
        p_store_id: storeId,
        p_delivery_area_fee_id: deliveryAreaFeeId,
        p_reason: reason,
      }));
    },

    async getNotifications() {
      return unwrap(await client.rpc('merchant_get_notifications'));
    },

    async markNotificationRead(notificationId) {
      unwrap(await client.rpc('merchant_mark_notification_read', {
        p_notification_id: notificationId,
      }));
    },

    async setStoreOpen(storeId, isOpen) {
      unwrap(await client.from('stores').update({ is_open: isOpen }).eq('id', storeId));
    },

    async updateStoreDetails(storeId, payload) {
      unwrap(await client.from('stores').update(payload).eq('id', storeId));
    },

    async updateStoreLocation(storeId, latitude, longitude) {
      unwrap(await client.rpc('merchant_update_store_location', {
        p_store_id: storeId,
        p_latitude: latitude,
        p_longitude: longitude,
      }));
    },

    async getStoreOrders(storeId) {
      return unwrap(await client.rpc('merchant_get_store_orders', {
        p_store_id: storeId,
      }));
    },

    async updateOrderStatus(orderId, status, note = null) {
      unwrap(await client.rpc('merchant_update_order_status', {
        p_order_id: orderId,
        p_new_status: status,
        p_note: note,
      }));
    },

    async getMerchantApplications(userId) {
      return unwrap(await client.from('merchants')
        .select('id,verification_status')
        .eq('owner_user_id', userId)) || [];
    },

    async getOwnedStoreCount(merchantIds) {
      const result = await client.from('stores')
        .select('id', { count: 'exact', head: true })
        .in('merchant_id', merchantIds);
      if (result.error) throw result.error;
      return result.count || 0;
    },

    async getPendingMerchantApplication(userId) {
      const rows = unwrap(await client.from('merchant_applications')
        .select('id,business_name,application_status,review_notes,submitted_at,merchant_id,store_id')
        .eq('user_id', userId)
        .in('application_status', ['pending', 'under_review'])
        .order('submitted_at', { ascending: false })
        .limit(1));
      return rows && rows[0] ? rows[0] : null;
    },

    async submitMerchantApplication(payload) {
      unwrap(await client.from('merchant_applications').insert(payload));
    },
  };
}
