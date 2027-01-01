import assert from 'node:assert/strict';
import test from 'node:test';

import { createFinancialAdminService } from '../../src/modules/administration/financial-admin-service.js';

function fakeClient(responses = {}) {
  const calls = [];
  return {
    calls,
    rpc(name, parameters) {
      calls.push(['rpc', name, parameters]);
      const response = responses[name] || { data: name, error: null };
      return Promise.resolve(response);
    },
    functions: {
      async invoke(name, options) {
        calls.push(['invoke', name, options]);
        return { data: { message: 'updated' }, error: null };
      },
    },
  };
}

test('financial dashboard reads preserve all seven existing RPC contracts', async () => {
  const client = fakeClient({
    admin_list_order_financial_ledger: { data: [{ id: 'ledger-1' }], error: null },
    admin_list_driver_earnings: { data: [{ id: 'earning-1' }], error: null },
    admin_list_merchant_settlements: { data: { outstanding: [], history: [] }, error: null },
    admin_get_eft_bank_settings: { data: { is_configured: true }, error: null },
    admin_list_pending_eft_payments: { data: [], error: null },
    admin_list_pending_order_refunds: { data: [], error: null },
    admin_list_staff_accounts: { data: [], error: null },
  });
  const result = await createFinancialAdminService(client).getDashboardData();

  assert.deepEqual(result, {
    ledger: [{ id: 'ledger-1' }],
    earnings: [{ id: 'earning-1' }],
    merchantSettlements: { outstanding: [], history: [] },
    eftBank: { is_configured: true },
    pendingEft: [],
    pendingRefunds: [],
    staffAccounts: [],
  });
  assert.deepEqual(client.calls, [
    ['rpc', 'admin_list_order_financial_ledger', { p_fulfilment_state: 'all' }],
    ['rpc', 'admin_list_driver_earnings', { p_status: 'all' }],
    ['rpc', 'admin_list_merchant_settlements', undefined],
    ['rpc', 'admin_get_eft_bank_settings', undefined],
    ['rpc', 'admin_list_pending_eft_payments', undefined],
    ['rpc', 'admin_list_pending_order_refunds', undefined],
    ['rpc', 'admin_list_staff_accounts', undefined],
  ]);
});

test('financial settings and EFT updates preserve existing parameters', async () => {
  const client = fakeClient();
  const service = createFinancialAdminService(client);

  await service.getFinancialSettings();
  await service.updateFinancialSettings(2000);
  await service.updateEftBankSettings({
    p_account_holder: 'Dash Express',
    p_bank_name: 'Example Bank',
    p_account_number: '0000000000',
    p_account_type: 'Business',
    p_branch_code: '000000',
    p_payment_instructions: 'Use the order number',
  });

  assert.deepEqual(client.calls, [
    ['rpc', 'admin_get_financial_settings', undefined],
    ['rpc', 'admin_update_financial_settings', {
      p_service_fee_basis_points: 0,
      p_driver_earning_cents: 2000,
    }],
    ['rpc', 'admin_update_eft_bank_settings', {
      p_account_holder: 'Dash Express',
      p_bank_name: 'Example Bank',
      p_account_number: '0000000000',
      p_account_type: 'Business',
      p_branch_code: '000000',
      p_payment_instructions: 'Use the order number',
    }],
  ]);
});

test('financial payment, refund and payout writes preserve exact RPC contracts', async () => {
  const client = fakeClient();
  const service = createFinancialAdminService(client);

  await service.markEftPaymentReceived('payment-1', 'bank-ref-1');
  await service.approveOrderRefund('refund-1');
  await service.markOrderRefundPaid('refund-1', 'refund-bank-ref');
  await service.markMerchantPayoutPaid('merchant-1', 'merchant-bank-ref');
  await service.markDriverPayoutPaid('driver-1', 'driver-bank-ref');

  assert.deepEqual(client.calls, [
    ['rpc', 'admin_mark_eft_payment_received', {
      p_payment_id: 'payment-1',
      p_bank_statement_reference: 'bank-ref-1',
    }],
    ['rpc', 'admin_approve_order_refund', { p_refund_id: 'refund-1' }],
    ['rpc', 'admin_mark_order_refund_paid', {
      p_refund_id: 'refund-1',
      p_bank_transfer_reference: 'refund-bank-ref',
    }],
    ['rpc', 'admin_mark_merchant_payout_paid', {
      p_merchant_id: 'merchant-1',
      p_payout_reference: 'merchant-bank-ref',
    }],
    ['rpc', 'admin_mark_driver_payout_paid', {
      p_driver_id: 'driver-1',
      p_payout_reference: 'driver-bank-ref',
    }],
  ]);
});

test('staff authentication updates continue using the existing Edge Function', async () => {
  const client = fakeClient();
  const payload = { user_id: 'user-1', is_active: false, reason: 'Review' };

  const result = await createFinancialAdminService(client).updateStaffAuthentication(payload);
  assert.deepEqual(result, { data: { message: 'updated' }, error: null });
  assert.deepEqual(client.calls, [['invoke', 'manage-staff-auth', { body: payload }]]);
});

test('financial admin service propagates RPC errors', async () => {
  const error = new Error('Financial data request failed');
  const client = fakeClient({
    admin_get_financial_settings: { data: null, error },
  });

  await assert.rejects(createFinancialAdminService(client).getFinancialSettings(), error);
});
