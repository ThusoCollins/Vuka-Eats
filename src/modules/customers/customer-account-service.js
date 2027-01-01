async function invokeCustomerRpc(client, functionName, parameters) {
  const result = parameters === undefined
    ? await client.rpc(functionName)
    : await client.rpc(functionName, parameters);
  if (result.error) throw result.error;
  return result.data;
}

export async function isCustomerAccount(client) {
  return (await invokeCustomerRpc(client, 'is_customer_account')) === true;
}

export function getMyCustomerProfile(client) {
  return invokeCustomerRpc(client, 'get_my_customer_profile');
}

export function saveMyCustomerProfile(client, profile) {
  return invokeCustomerRpc(client, 'save_my_customer_profile', profile);
}

export function getMyCustomerNotifications(client) {
  return invokeCustomerRpc(client, 'get_my_customer_notifications');
}

export function getMyCustomerOrders(client) {
  return invokeCustomerRpc(client, 'get_my_customer_orders');
}
