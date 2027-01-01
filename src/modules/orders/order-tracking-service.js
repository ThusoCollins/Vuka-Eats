async function invokeOrderTrackingRpc(client, functionName, parameters) {
  const { data, error } = await client.rpc(functionName, parameters);
  if (error) throw error;
  return data;
}

export function getCustomerOrderStatus(client, trackingToken) {
  return invokeOrderTrackingRpc(client, 'get_customer_order_status', {
    p_tracking_token: trackingToken,
  });
}

export function cancelCustomerOrder(client, trackingToken, reason = null) {
  return invokeOrderTrackingRpc(client, 'cancel_customer_order', {
    p_tracking_token: trackingToken,
    p_reason: reason,
  });
}
