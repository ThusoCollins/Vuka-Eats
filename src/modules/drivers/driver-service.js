async function invokeDriverRpc(client, functionName, parameters) {
  const result = parameters === undefined
    ? await client.rpc(functionName)
    : await client.rpc(functionName, parameters);
  if (result.error) throw result.error;
  return result.data;
}

export function getDriverWorkspace(client) {
  return invokeDriverRpc(client, 'driver_get_workspace');
}

export function setDriverAvailability(client, isAvailable) {
  return invokeDriverRpc(client, 'driver_set_availability', {
    p_is_available: isAvailable,
  });
}

export function acceptDriverDelivery(client, orderId) {
  return invokeDriverRpc(client, 'driver_accept_delivery', {
    p_order_id: orderId,
  });
}

export function verifyDriverDeliveryPin(client, orderId, pin) {
  return invokeDriverRpc(client, 'driver_verify_delivery_pin', {
    p_order_id: orderId,
    p_pin: pin,
  });
}

export function updateDriverDeliveryStatus(client, orderId, status, note = null) {
  return invokeDriverRpc(client, 'driver_update_delivery_status', {
    p_order_id: orderId,
    p_new_status: status,
    p_note: note,
  });
}

export async function getDriverAccountAccess(client, userId) {
  const { data, error } = await client
    .from('users')
    .select('role,is_active')
    .eq('id', userId)
    .single();
  if (error) throw error;
  return data;
}
