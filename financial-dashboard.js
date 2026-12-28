(function(){
const db=window.vukaSupabase,$=s=>document.querySelector(s);
let ledger=[],earnings=[],merchantSettlements={outstanding:[],history:[]},pendingEft=[],pendingRefunds=[],staffAccounts=[];
const money=c=>'R'+(Number(c||0)/100).toFixed(2);
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
function note(node,text,error=false){node.textContent=text;node.classList.toggle('error',error);}
function pill(value){const v=String(value||'unknown');return '<span class="pill '+esc(v)+'">'+esc(v.replaceAll('_',' '))+'</span>';}
async function checkAdmin(session){
 if(!session){$('#loginPanel').hidden=false;$('#dashboard').hidden=true;return;}
 const access=await window.vukaAdminAccess(session);
 if(!access.authorized){$('#loginPanel').hidden=false;$('#dashboard').hidden=true;note($('#loginMessage'),access.reason==='verification_error'?'Could not verify administrator access: '+access.error.message:access.reason==='not_admin'?'This account does not have administrator access.':'Your administrator session has expired. Please sign in again.',true);return;}
 const data=access.profile;
 $('#loginPanel').hidden=true;$('#dashboard').hidden=false;$('#adminIdentity').textContent='Signed in as '+(data.full_name||session.user.email)+' (administrator)';
 await refreshAll();
}
async function loadSettings(){
 const {data,error}=await db.rpc('admin_get_financial_settings');
 if(error)throw error;
 $('#settingsForm').elements.driverEarning.value=(Number(data.driver_earning_cents||0)/100).toFixed(2);
}
function renderLedger(){
 const rows=ledger;const activeRows=rows.filter(x=>!['cancelled','failed'].includes(x.fulfilment_state));
 $('#ledgerRows').innerHTML=rows.length?rows.map(x=>'<tr><td>#'+esc(x.order_number||'')+'</td><td>'+esc(x.merchant_name||'Merchant')+'</td><td>'+money(x.food_subtotal_cents)+'</td><td>'+money(x.service_fee_cents)+'</td><td>'+money(x.delivery_fee_cents)+'</td><td>'+money(x.driver_earning_cents)+'</td><td>'+money(x.delivery_margin_cents)+'</td><td>'+pill(x.fulfilment_state)+'</td><td>'+pill(x.driver_payout_state)+'</td><td>'+pill(x.payment_state)+'</td></tr>').join(''):'<tr><td colspan="10" class="empty">No financial ledger records yet.</td></tr>';
 const completed=rows.filter(x=>x.fulfilment_state==='completed');
 $('#serviceFees').textContent=money(activeRows.reduce((s,x)=>s+Number(x.service_fee_cents||0),0));
 $('#deliveryFees').textContent=money(activeRows.reduce((s,x)=>s+Number(x.delivery_fee_cents||0),0));
 $('#merchantFood').textContent=money(completed.reduce((s,x)=>s+Number(x.food_subtotal_cents||0),0));
}
function renderMerchantSummary(){
 const totals=new Map();
 ledger.filter(x=>!['cancelled','failed'].includes(x.fulfilment_state)).forEach(x=>{
  const name=x.merchant_name||'Merchant';
  const current=totals.get(name)||{count:0,cents:0};
  current.count+=1;current.cents+=Number(x.food_subtotal_cents||0);totals.set(name,current);
 });
 const rows=Array.from(totals.entries()).sort((a,b)=>b[1].cents-a[1].cents);
 $('#merchantRows').innerHTML=rows.length?rows.map(([name,v])=>'<tr><td>'+esc(name)+'</td><td>'+v.count+'</td><td>'+money(v.cents)+'</td></tr>').join(''):'<tr><td colspan="3" class="empty">No merchant allocations recorded yet.</td></tr>';
}
function renderMerchantSettlements(){
 const outstanding=Array.isArray(merchantSettlements.outstanding)?merchantSettlements.outstanding:[];
 $('#merchantSettlementRows').innerHTML=outstanding.length?outstanding.map(x=>'<tr><td>'+esc(x.merchant_name||'Merchant')+'</td><td>'+Number(x.orders_count||0)+'</td><td>'+money(x.total_cents)+'</td><td>'+(x.first_order_at?new Date(x.first_order_at).toLocaleDateString('en-ZA'):'-')+' to '+(x.last_order_at?new Date(x.last_order_at).toLocaleDateString('en-ZA'):'-')+'</td><td><form class="payout-action" data-merchant-payout="'+esc(x.merchant_id)+'"><input name="reference" maxlength="120" placeholder="Bank transfer reference" required><button type="submit">Record transfer</button></form></td></tr>').join(''):'<tr><td colspan="5" class="empty">No outstanding completed orders to settle.</td></tr>';
 const history=Array.isArray(merchantSettlements.history)?merchantSettlements.history:[];
 $('#merchantSettlementHistoryRows').innerHTML=history.length?history.map(x=>'<tr><td>'+esc(x.merchant_name||'Merchant')+'</td><td>#'+esc(x.order_number||'')+'</td><td>'+money(x.amount_cents)+'</td><td>'+new Date(x.paid_at).toLocaleString('en-ZA')+'</td><td>'+esc(x.payout_reference||'-')+'</td></tr>').join(''):'<tr><td colspan="5" class="empty">No merchant transfers have been recorded.</td></tr>';
}
function renderEarnings(){
 const filter=$('#payoutFilter').value;
 const outstanding=earnings.filter(x=>x.status==='outstanding');
 const grouped=new Map();
 outstanding.forEach(x=>{
  const id=x.driver_id||'unknown';
  const current=grouped.get(id)||{id,name:x.driver_name||'Driver name unavailable',count:0,cents:0,first:null,last:null};
  const date=x.created_at?new Date(x.created_at):null;
  current.count+=1;current.cents+=Number(x.amount_cents||0);
  if(date&&!Number.isNaN(date.getTime())){
   if(!current.first||date<current.first)current.first=date;
   if(!current.last||date>current.last)current.last=date;
  }
  grouped.set(id,current);
 });
 const summaries=Array.from(grouped.values()).sort((a,b)=>b.cents-a.cents);
 const dateLabel=d=>d?d.toLocaleDateString('en-ZA'):'-';
 $('#driverSummaryRows').innerHTML=summaries.length?summaries.map(x=>'<tr><td>'+esc(x.name)+'</td><td>'+x.count+'</td><td>'+money(x.cents)+'</td><td>'+dateLabel(x.first)+' to '+dateLabel(x.last)+'</td><td><form class="payout-action" data-driver-payout="'+esc(x.id)+'"><input name="reference" maxlength="120" placeholder="Bank transfer reference" required><button type="submit">Record payout</button></form></td></tr>').join(''):'<tr><td colspan="5" class="empty">No outstanding driver payouts. Completed deliveries will appear here when a driver is assigned.</td></tr>';
 const rows=earnings.filter(x=>filter==='all'||x.status===filter);
 $('#payoutRows').innerHTML=rows.length?rows.map(x=>'<tr><td>'+esc(x.driver_name||'Driver')+'</td><td>#'+esc(x.order_number||'')+'</td><td>'+money(x.amount_cents)+'</td><td>'+pill(x.status)+'</td><td>'+new Date(x.created_at).toLocaleString('en-ZA')+'</td><td>'+(x.paid_at?new Date(x.paid_at).toLocaleString('en-ZA'):'-')+'</td><td>'+esc(x.payout_reference||'-')+'</td></tr>').join(''):'<tr><td colspan="7" class="empty">No driver payouts in this filter.</td></tr>';
 $('#driverOutstanding').textContent=money(outstanding.reduce((s,x)=>s+Number(x.amount_cents||0),0));
}
function renderPendingRefunds(){
 const rows=Array.isArray(pendingRefunds)?pendingRefunds:[];
 $('#pendingRefundRows').innerHTML=rows.length?rows.map(x=>'<tr><td>#'+esc(x.order_number)+'<br>'+pill(x.status)+'</td><td>'+esc(x.customer_name||'Customer')+'<br><small>'+esc(x.customer_phone||'')+'</small></td><td>'+esc(x.store_name||'Food business')+'</td><td>'+money(x.amount_cents)+'</td><td>'+esc(x.reason||'')+'</td><td>'+esc(x.payment_reference||'')+'</td><td>'+(x.status==='pending'?'<button type="button" data-refund-approve="'+esc(x.refund_id)+'">Approve refund</button>':'<form class="refund-action" data-refund-id="'+esc(x.refund_id)+'"><input name="bankReference" maxlength="120" placeholder="Refund bank reference" required><button type="submit">Record completed transfer</button></form>')+'</td></tr>').join(''):'<tr><td colspan="7" class="empty">No outstanding refund requests.</td></tr>';
}
function renderStaffAccounts(){
 const query=$('#staffAccountSearch').value.trim().toLowerCase();
 const filter=$('#staffAccountFilter').value;
 const rows=staffAccounts.filter(x=>(filter==='all'||(filter==='active'?x.is_active:!x.is_active))&&[x.full_name,x.email,x.business_name,x.store_name,x.role].join(' ').toLowerCase().includes(query));
 $('#staffAccountRows').innerHTML=rows.length?rows.map(x=>{
  const status=x.is_active?'Active':'Suspended';
  const details=x.role==='driver'?'Driver account':(x.business_name||x.store_name||'Merchant account');
  const reason=x.is_active?'Reason for suspension':'Reason for reactivation';
  const action=x.is_active?'Suspend account':'Reactivate account';
  return '<tr><td><strong>'+esc(x.full_name||'Staff member')+'</strong><br><small>Created '+(x.created_at?new Date(x.created_at).toLocaleDateString('en-ZA'):'-')+'</small></td><td>'+esc(x.email||'')+'</td><td>'+esc(x.role.replaceAll('_',' '))+'</td><td>'+esc(details)+'</td><td>'+pill(status.toLowerCase())+(x.suspension_reason?'<br><small>'+esc(x.suspension_reason)+'</small>':'')+'</td><td><form class="staff-status-action" data-staff-user="'+esc(x.user_id)+'" data-next-active="'+String(!x.is_active)+'"><input name="reason" maxlength="500" minlength="3" placeholder="'+reason+'" required><button type="submit" class="'+(x.is_active?'danger-button':'')+'">'+action+'</button></form></td></tr>';
 }).join(''):'<tr><td colspan="6" class="empty">No staff accounts match this filter.</td></tr>';
}
function renderPendingEft(){
 const rows=Array.isArray(pendingEft)?pendingEft:[];
 $('#pendingEftRows').innerHTML=rows.length?rows.map(x=>'<tr><td>#'+esc(x.order_number)+'</td><td>'+esc(x.customer_name||'Customer')+'<br><small>'+esc(x.customer_phone||'')+'</small></td><td>'+esc(x.store_name||'Food business')+'</td><td>'+money(x.amount_cents)+'</td><td><strong>'+esc(x.payment_reference||'')+'</strong></td><td>'+new Date(x.created_at).toLocaleString('en-ZA')+'</td><td><form class="eft-verify-action" data-eft-payment="'+esc(x.payment_id)+'"><input name="bankReference" maxlength="120" placeholder="Bank statement reference" required><button type="submit">Confirm cleared payment</button></form></td></tr>').join(''):'<tr><td colspan="7" class="empty">No pending EFT payments.</td></tr>';
}
async function refreshAll(){
 note($('#notice'),'Loading financial records...');
 const [l,e,m,b,p,r,a]=await Promise.all([
  db.rpc('admin_list_order_financial_ledger',{p_fulfilment_state:'all'}),
  db.rpc('admin_list_driver_earnings',{p_status:'all'}),
  db.rpc('admin_list_merchant_settlements'),
  db.rpc('admin_get_eft_bank_settings'),
  db.rpc('admin_list_pending_eft_payments'),
  db.rpc('admin_list_pending_order_refunds'),
  db.rpc('admin_list_staff_accounts')
 ]);
 if(l.error)throw l.error;if(e.error)throw e.error;if(m.error)throw m.error;if(b.error)throw b.error;if(p.error)throw p.error;if(r.error)throw r.error;if(a.error)throw a.error;
 ledger=Array.isArray(l.data)?l.data:[];earnings=Array.isArray(e.data)?e.data:[];merchantSettlements=m.data||{outstanding:[],history:[]};pendingEft=Array.isArray(p.data)?p.data:[];pendingRefunds=Array.isArray(r.data)?r.data:[];staffAccounts=Array.isArray(a.data)?a.data:[];
 renderLedger();renderMerchantSummary();renderMerchantSettlements();renderEarnings();renderPendingEft();renderPendingRefunds();renderStaffAccounts();
 const bf=$('#eftBankForm'),v=b.data||{};
 bf.elements.accountHolder.value=v.account_holder||'';
 bf.elements.bankName.value=v.bank_name||'';
 bf.elements.accountNumber.value=v.account_number||'';
 bf.elements.accountType.value=v.account_type||'';
 bf.elements.branchCode.value=v.branch_code||'';
 bf.elements.paymentInstructions.value=v.payment_instructions||'Use your Dash Express order number as the EFT payment reference. Pay the exact order total.';
 note($('#eftBankMessage'),v.is_configured?'EFT bank details are configured. Last updated: '+(v.updated_at?new Date(v.updated_at).toLocaleString('en-ZA'):'date unavailable')+'.':'EFT bank details have not been configured. Customers cannot place EFT orders until these details are saved.');
 await loadSettings();
 note($('#notice'),'Financial records loaded. Allocations are not proof of customer payment or merchant settlement.');
}
$('#loginForm').addEventListener('submit',async event=>{
 event.preventDefault();const form=event.currentTarget,button=form.querySelector('button');button.disabled=true;note($('#loginMessage'),'Signing in...');
 const {data,error}=await db.auth.signInWithPassword({email:form.elements.email.value.trim(),password:form.elements.password.value});
 if(error)note($('#loginMessage'),error.message,true);else await checkAdmin(data.session);
 button.disabled=false;
});
$('#settingsForm').addEventListener('submit',async event=>{
 event.preventDefault();const form=event.currentTarget,button=$('#saveSettings');button.disabled=true;
 try{const cents=Math.round(Number(form.elements.driverEarning.value)*100);const {error}=await db.rpc('admin_update_financial_settings',{p_service_fee_basis_points:0,p_driver_earning_cents:cents});if(error)throw error;note($('#settingsMessage'),'Driver earning updated. This applies to new orders only.');}
 catch(e){note($('#settingsMessage'),e.message,true);}finally{button.disabled=false;}
});
$('#eftBankForm').addEventListener('submit',async event=>{
 event.preventDefault();const form=event.currentTarget,button=$('#saveEftBank');button.disabled=true;
 try{
  const {error}=await db.rpc('admin_update_eft_bank_settings',{
   p_account_holder:form.elements.accountHolder.value.trim(),
   p_bank_name:form.elements.bankName.value.trim(),
   p_account_number:form.elements.accountNumber.value.trim(),
   p_account_type:form.elements.accountType.value.trim(),
   p_branch_code:form.elements.branchCode.value.trim(),
   p_payment_instructions:form.elements.paymentInstructions.value.trim()
  });
  if(error)throw error;
  note($('#eftBankMessage'),'EFT bank details saved. Customers can now use EFT at checkout.');
 }catch(e){note($('#eftBankMessage'),e.message,true);}finally{button.disabled=false;}
});
$('#pendingEftRows').addEventListener('submit',async event=>{
 const form=event.target.closest('[data-eft-payment]');if(!form)return;event.preventDefault();
 if(!window.confirm('Confirm only if the full payment has cleared and is visible in the Dash Express bank account. Release this order to the food business?'))return;
 const button=form.querySelector('button');button.disabled=true;button.textContent='Verifying...';
 try{
  const {error}=await db.rpc('admin_mark_eft_payment_received',{p_payment_id:form.dataset.eftPayment,p_bank_statement_reference:form.elements.bankReference.value.trim()});
  if(error)throw error;
  await refreshAll();
  note($('#notice'),'EFT payment verified and order released to the food business.');
 }catch(e){note($('#notice'),e.message,true);button.disabled=false;button.textContent='Confirm cleared payment';}
});
$('#pendingRefundRows').addEventListener('click',async event=>{
  const button=event.target.closest('[data-refund-approve]');if(!button)return;
  if(!window.confirm('Approve this refund request? Approval does not transfer money. The refund will remain approved until the bank transfer is completed and recorded.'))return;
  button.disabled=true;button.textContent='Approving...';
  try{
   const {error}=await db.rpc('admin_approve_order_refund',{p_refund_id:button.dataset.refundApprove});
   if(error)throw error;
   await refreshAll();
   note($('#notice'),'Refund approved. Complete the bank transfer before recording it as refunded.');
  }catch(e){note($('#notice'),e.message,true);button.disabled=false;button.textContent='Approve refund';}
 });
$('#pendingRefundRows').addEventListener('submit',async event=>{
 const form=event.target.closest('[data-refund-id]');if(!form)return;event.preventDefault();
 if(!window.confirm('Confirm only after the approved refund amount (food subtotal plus delivery fee, excluding the service fee) has been transferred to the customer and is visible in the bank account. Record this refund as completed?'))return;
 const button=form.querySelector('button');button.disabled=true;button.textContent='Recording...';
 try{
  const {error}=await db.rpc('admin_mark_order_refund_paid',{p_refund_id:form.dataset.refundId,p_bank_transfer_reference:form.elements.bankReference.value.trim()});
  if(error)throw error;
  await refreshAll();
  note($('#notice'),'Refund transfer recorded as completed. The associated EFT payment is now marked refunded.');
 }catch(e){note($('#notice'),e.message,true);button.disabled=false;button.textContent='Record completed refund';}
});
$('#staffAccountRows').addEventListener('submit',async event=>{
 const form=event.target.closest('[data-staff-user]');if(!form)return;event.preventDefault();
 const nextActive=form.dataset.nextActive==='true';
 const reason=form.elements.reason.value.trim();
 const action=nextActive?'reactivate':'suspend';
 if(!window.confirm('Confirm that you want to '+action+' this staff account? '+(nextActive?'Supabase sign-in will be restored. The merchant store will remain unpublished and closed until reviewed.':'Supabase sign-in and Dash Express staff access will be blocked.')))return;
 const button=form.querySelector('button');button.disabled=true;button.textContent=nextActive?'Reactivating...':'Suspending...';
 try{
  const {data,error}=await db.functions.invoke('manage-staff-auth',{body:{user_id:form.dataset.staffUser,is_active:nextActive,reason}});
  if(error)throw error;
  if(data?.error)throw new Error(data.error);
  await refreshAll();
  note($('#notice'),data?.message||'Staff account status updated in Supabase Authentication and Dash Express.');
 }catch(e){let serverMessage='';try{const response=e?.context;if(response&&typeof response.clone==='function'){const body=await response.clone().text();if(body){try{const parsed=JSON.parse(body);serverMessage=[parsed.error||parsed.message,parsed.diagnostic?'Diagnostic: '+JSON.stringify(parsed.diagnostic):''].filter(Boolean).join(' | ')||body;}catch(_parseError){serverMessage=body;}}}}catch(_readError){}const detail=[e?.name,e?.message,serverMessage,e?.cause?.message].filter(Boolean).join(' | ');note($('#notice'),'Staff authentication request failed: '+(detail||'No additional error details were returned.'),true);button.disabled=false;button.textContent=nextActive?'Reactivate account':'Suspend account';}
});
$('#staffAccountSearch').addEventListener('input',renderStaffAccounts);
$('#staffAccountFilter').addEventListener('change',renderStaffAccounts);
$('#refreshStaffAccounts').addEventListener('click',()=>refreshAll().catch(e=>note($('#notice'),e.message,true)));
$('#refreshRefunds').addEventListener('click',()=>refreshAll().catch(e=>note($('#notice'),e.message,true)));
$('#refreshEft').addEventListener('click',()=>refreshAll().catch(e=>note($('#notice'),e.message,true)));
$('#payoutFilter').addEventListener('change',renderEarnings);
$('#refresh').addEventListener('click',()=>refreshAll().catch(e=>note($('#notice'),e.message,true)));
$('#merchantSettlementRows').addEventListener('submit',async event=>{
 const form=event.target.closest('[data-merchant-payout]');if(!form)return;event.preventDefault();
 const button=form.querySelector('button');button.disabled=true;
 try{
  const {data,error}=await db.rpc('admin_mark_merchant_payout_paid',{p_merchant_id:form.dataset.merchantPayout,p_payout_reference:form.elements.reference.value.trim()});
  if(error)throw error;
  await refreshAll();
  note($('#notice'),'Merchant transfer recorded: '+data.orders_paid+' orders, '+money(data.total_paid_cents)+'. Reference: '+data.payout_reference+'.');
 }catch(e){note($('#notice'),e.message,true);button.disabled=false;}
});
$('#driverSummaryRows').addEventListener('submit',async event=>{
 const form=event.target.closest('[data-driver-payout]');if(!form)return;event.preventDefault();
 const button=form.querySelector('button');button.disabled=true;
 try{
  const {data,error}=await db.rpc('admin_mark_driver_payout_paid',{p_driver_id:form.dataset.driverPayout,p_payout_reference:form.elements.reference.value.trim()});
  if(error)throw error;
  await refreshAll();
  note($('#notice'),'Payout recorded: '+data.deliveries_paid+' deliveries, '+money(data.total_paid_cents)+'. Reference: '+data.payout_reference+'.');
 }catch(e){note($('#notice'),e.message,true);button.disabled=false;}
});
function showAdminSection(name){
 document.querySelectorAll('[data-admin-section]').forEach(button=>button.classList.toggle('active',button.dataset.adminSection===name));
 $('#adminOverviewSection').hidden=name!=='overview';
 $('#adminPaymentsSection').hidden=name!=='payments';
 $('#adminStaffSection').hidden=name!=='staff';
 $('#adminRecordsSection').hidden=name!=='records';
 $('#adminPayoutsSection').hidden=name!=='payouts';
}
document.querySelectorAll('[data-admin-section]').forEach(button=>button.addEventListener('click',()=>showAdminSection(button.dataset.adminSection)));
$('#signOut').addEventListener('click',async()=>{await db.auth.signOut();location.reload();});
if(!db){note($('#loginMessage'),'Supabase did not initialise. Check the client configuration.',true);return;}
db.auth.getSession().then(({data,error})=>{if(error){$('#loginPanel').hidden=false;note($('#loginMessage'),error.message,true);}else checkAdmin(data.session);});
db.auth.onAuthStateChange((_event,session)=>setTimeout(()=>checkAdmin(session),0));
})();