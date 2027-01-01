function unwrap(result) {
  if (result.error) throw result.error;
  return result.data;
}

export function createFinancialAdminService(client) {
  return {
    async getDashboardData() {
      const [ledger, earnings, merchantSettlements, eftBank, pendingEft, pendingRefunds, staffAccounts] = await Promise.all([
        client.rpc('admin_list_order_financial_ledger', { p_fulfilment_state: 'all' }),
        client.rpc('admin_list_driver_earnings', { p_status: 'all' }),
        client.rpc('admin_list_merchant_settlements'),
        client.rpc('admin_get_eft_bank_settings'),
        client.rpc('admin_list_pending_eft_payments'),
        client.rpc('admin_list_pending_order_refunds'),
        client.rpc('admin_list_staff_accounts'),
      ]);

      return {
        ledger: unwrap(ledger),
        earnings: unwrap(earnings),
        merchantSettlements: unwrap(merchantSettlements),
        eftBank: unwrap(eftBank),
        pendingEft: unwrap(pendingEft),
        pendingRefunds: unwrap(pendingRefunds),
        staffAccounts: unwrap(staffAccounts),
      };
    },

    async getFinancialSettings() {
      return unwrap(await client.rpc('admin_get_financial_settings'));
    },

    async updateFinancialSettings(driverEarningCents) {
      return unwrap(await client.rpc('admin_update_financial_settings', {
        p_service_fee_basis_points: 0,
        p_driver_earning_cents: driverEarningCents,
      }));
    },

    async updateEftBankSettings(settings) {
      return unwrap(await client.rpc('admin_update_eft_bank_settings', settings));
    },

    async markEftPaymentReceived(paymentId, bankStatementReference) {
      return unwrap(await client.rpc('admin_mark_eft_payment_received', {
        p_payment_id: paymentId,
        p_bank_statement_reference: bankStatementReference,
      }));
    },

    async approveOrderRefund(refundId) {
      return unwrap(await client.rpc('admin_approve_order_refund', {
        p_refund_id: refundId,
      }));
    },

    async markOrderRefundPaid(refundId, bankTransferReference) {
      return unwrap(await client.rpc('admin_mark_order_refund_paid', {
        p_refund_id: refundId,
        p_bank_transfer_reference: bankTransferReference,
      }));
    },

    async updateStaffAuthentication(payload) {
      return client.functions.invoke('manage-staff-auth', { body: payload });
    },

    async markMerchantPayoutPaid(merchantId, payoutReference) {
      return unwrap(await client.rpc('admin_mark_merchant_payout_paid', {
        p_merchant_id: merchantId,
        p_payout_reference: payoutReference,
      }));
    },

    async markDriverPayoutPaid(driverId, payoutReference) {
      return unwrap(await client.rpc('admin_mark_driver_payout_paid', {
        p_driver_id: driverId,
        p_payout_reference: payoutReference,
      }));
    },
  };
}
