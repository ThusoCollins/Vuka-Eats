(function(){
const db=window.vukaSupabase,$=id=>document.getElementById(id);
const labels={
 pending_payment:'Awaiting EFT payment',
 placed:'Order placed',
 accepted:'Accepted by food business',
 preparing:'Being prepared',
 ready_for_pickup:'Ready for pickup',
 assigned:'Driver assigned',
 picked_up:'Picked up by driver',
 in_transit:'On the way',
 delivered:'Delivered',
 cancelled:'Cancelled',
 failed:'Unable to complete'
};
const stages=['pending_payment','placed','accepted','preparing','ready_for_pickup','assigned','picked_up','in_transit','delivered'];
function esc(v){return String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function date(v){const d=new Date(v);return Number.isNaN(d.getTime())?'Time unavailable':d.toLocaleString();}
function money(cents){return 'R'+(Number(cents||0)/100).toFixed(2);}
let trackingTimer=null,currentToken=null,requestInProgress=false;
function renderRefundPanel(data){
 const refund=data.refund;
 if(!refund)return '';
 const status=refund.status==='pending'?'Refund requested':refund.status==='approved'?'Refund approved':'Refund completed';
 const merchantCancelled=String(refund.reason||'').startsWith('Food business cancelled the order.');
 const detail=merchantCancelled
  ?(refund.status==='pending'
    ?'Unfortunately, '+(data.store_name||'the food business')+' could not fulfil your order. We apologise. Your refund is being processed and will be returned to your account shortly. Thank you for choosing Dash Express. We hope to serve you again.'
    :refund.status==='approved'
      ?'Your refund has been approved and the bank transfer is being arranged. Your money will be returned to your account shortly. We apologise for the inconvenience and hope to serve you again.'
      :'Your refund has been transferred. We apologise again for the inconvenience and hope to serve you another time. Thank you for choosing Dash Express.')
  :(refund.status==='pending'?'Your request is awaiting administrator review.':refund.status==='approved'?'Your refund has been approved. The bank transfer is still being processed.':'Your refund has been transferred. Check your bank account for the funds.');
 const reason=merchantCancelled?'The food business could not fulfil the order.':refund.reason||'';
 return '<section class="refund-status-panel"><strong>'+esc(status)+'</strong><p>'+esc(detail)+'</p><dl><div><dt>Refund amount</dt><dd>'+money(refund.amount_cents)+'</dd></div><div><dt>Reason</dt><dd>'+esc(reason)+'</dd></div><div><dt>Requested</dt><dd>'+esc(date(refund.requested_at))+'</dd></div>'+(refund.approved_at?'<div><dt>Approved</dt><dd>'+esc(date(refund.approved_at))+'</dd></div>':'')+(refund.refunded_at?'<div><dt>Refunded</dt><dd>'+esc(date(refund.refunded_at))+'</dd></div>':'')+(refund.bank_transfer_reference?'<div><dt>Bank reference</dt><dd>'+esc(refund.bank_transfer_reference)+'</dd></div>':'')+'</dl></section>';
}
function renderCancellationAction(data){
 if(data.status==='pending_payment')return '<div class="track-cancel-wrap"><p>Your EFT payment has not yet been verified. You can cancel this unpaid order immediately.</p><button id="cancelOrderButton" class="secondary-button" type="button">Cancel order</button></div>';
 if(data.status!=='placed'||data.payment_status!=='paid'||!data.created_at||data.refund)return '';
 const eligibleAt=new Date(data.created_at).getTime()+15*60*1000;
 const remaining=eligibleAt-Date.now();
 if(remaining>0){
  const minutes=Math.floor(remaining/60000),seconds=Math.floor((remaining%60000)/1000);
  return '<div class="track-cancel-wrap"><strong>Waiting for food business acceptance</strong><p>You can request cancellation if the food business has not accepted your order 15 minutes after placing your order. Time remaining: <strong>'+String(minutes).padStart(2,'0')+':'+String(seconds).padStart(2,'0')+'</strong>.</p></div>';
 }
 return '<div class="track-cancel-wrap"><strong>Food business has not accepted your order</strong><p>More than 15 minutes have passed since you placed your order. You can now request cancellation and a refund. The R10 service fee is non-refundable.</p><label for="cancelReason">Reason for cancellation</label><select id="cancelReason" required><option value="">Choose a reason</option><option value="The food business is taking too long to accept my order">The food business is taking too long to accept my order</option><option value="I no longer want this order">I no longer want this order</option><option value="I placed the order by mistake">I placed the order by mistake</option><option value="I cannot receive the order">I cannot receive the order</option><option value="Other">Other</option></select><input id="cancelOtherReason" type="text" maxlength="300" placeholder="Please explain" hidden><button id="cancelOrderButton" class="secondary-button" type="button">Request cancellation and refund</button></div>';
}
function renderPaymentPanel(data){
 if(data.status==='cancelled'||data.status==='failed'||data.refund)return '';
 if(data.payment_method!=='eft_manual')return '';
 if(data.payment_status==='paid'){
  return '<section class="eft-payment-panel paid"><strong>Payment verified</strong><p>Dash Express has verified your EFT payment. Your order has been released to the food business.</p>'+'</section>';
 }
 const b=data.eft_bank_details||{};
 return '<section class="eft-payment-panel"><span class="pin-eyebrow">AWAITING EFT PAYMENT</span><h3>Transfer '+money(data.total_cents)+'</h3><p>Use this exact reference when making your transfer:</p><strong class="eft-reference">'+esc(data.payment_reference||'')+'</strong><dl>'+
 '<div><dt>Account holder</dt><dd>'+esc(b.account_holder||'')+'</dd></div>'+
 '<div><dt>Bank</dt><dd>'+esc(b.bank_name||'')+'</dd></div>'+
 '<div><dt>Account number</dt><dd>'+esc(b.account_number||'')+'</dd></div>'+
 '<div><dt>Account type</dt><dd>'+esc(b.account_type||'')+'</dd></div>'+
 '<div><dt>Branch code</dt><dd>'+esc(b.branch_code||'')+'</dd></div></dl>'+
 '<p>'+esc(b.payment_instructions||'Transfer the exact order total using the reference above.')+'</p>'+
 '<p class="eft-payment-warning">Your order will remain on hold until the funds have cleared and Dash Express verifies the payment. A proof-of-payment screenshot does not release the order.</p></section>';
}
function renderTimeline(data){
 const events=Array.isArray(data.events)?data.events:[];
 const terminal=['cancelled','failed'].includes(data.status);
 const currentIndex=stages.indexOf(data.status);
 const history=events.length?events:[{to_status:data.status||'placed',created_at:data.created_at}];
 const timeline=history.map((event,index)=>{
  const status=event.to_status||'placed';
  const isCurrent=index===history.length-1;
  return '<li class="timeline-event '+(isCurrent?'current':'complete')+'"><span class="timeline-dot" aria-hidden="true"></span><div class="timeline-copy"><strong>'+esc(labels[status]||status)+'</strong><time>'+esc(date(event.created_at))+'</time></div></li>';
 }).join('');
 const upcoming=!terminal&&currentIndex>=0?stages.slice(currentIndex+1).map(status=>'<li class="timeline-event upcoming"><span class="timeline-dot" aria-hidden="true"></span><div class="timeline-copy"><strong>'+esc(labels[status])+'</strong><span>Pending</span></div></li>').join(''):'';
 return '<section class="tracking-progress"><div class="tracking-progress-head"><h3>Order progress</h3><span class="tracking-current">'+esc(labels[data.status]||data.status)+'</span></div><ol class="tracking-timeline">'+timeline+upcoming+'</ol></section>';
}
async function check(token){
 if(requestInProgress)return;
 requestInProgress=true;
 try{
  const {data,error}=await db.rpc('get_customer_order_status',{p_tracking_token:token});
  if(error)throw error;
  if(!data)throw new Error('No order was found for that tracking code. Check the code and try again.');
  const terminal=['delivered','cancelled','failed'].includes(data.status);
  const pinStatuses=['assigned','picked_up','in_transit'];
  const pinPanel=data.status==='pending_payment'?'':(data.delivery_pin&&pinStatuses.includes(data.status)
   ?'<section class="delivery-pin-panel"><span class="pin-eyebrow">DELIVERY CONFIRMATION PIN</span><strong class="delivery-pin-value">'+esc(data.delivery_pin)+'</strong><p>Show this PIN to your driver when they hand over your order. You can return to this tracking page if you need to check it again.</p></section>'
   :(['placed','accepted','preparing','ready_for_pickup'].includes(data.status)
    ?'<section class="delivery-pin-pending"><strong>Delivery PIN not available yet</strong><p>Your PIN will appear here once a driver accepts your delivery. You do not need to memorise or save it.</p></section>'
    :''));
  $('trackResult').innerHTML=
   '<h2>Order #'+esc(data.order_number)+'</h2>'+
   renderPaymentPanel(data)+
   renderRefundPanel(data)+
   pinPanel+
   renderTimeline(data)+
   '<dl><div><dt>Food business</dt><dd>'+esc(data.store_name)+'</dd></div><div><dt>Current status</dt><dd>'+esc(labels[data.status]||data.status)+'</dd></div><div><dt>Order total</dt><dd>'+money(data.total_cents)+'</dd></div><div><dt>Last updated</dt><dd>'+esc(date(data.updated_at))+'</dd></div></dl>'+
   '<h3>Items</h3><ul class="track-items">'+(data.items||[]).map(i=>'<li>'+esc(i.quantity)+' × '+esc(i.name)+'</li>').join('')+'</ul>'+
   renderCancellationAction(data);
  $('trackResult').hidden=false;
  $('trackEmptyState').hidden=true;
  $('trackMessage').hidden=true;
  const reasonSelect=$('cancelReason'),otherReason=$('cancelOtherReason');
  if(reasonSelect&&otherReason)reasonSelect.addEventListener('change',()=>{otherReason.hidden=reasonSelect.value!=='Other';});
  const cancelButton=$('cancelOrderButton');
  if(cancelButton){
   cancelButton.addEventListener('click',async()=>{
    const selected=reasonSelect?reasonSelect.value:'';
    const reason=selected==='Other'?(otherReason?otherReason.value.trim():''):selected;
    if(data.status==='placed'&&!reason){showError(new Error('Choose a reason for requesting cancellation.'));return;}
    if(selected==='Other'&&reason.length<3){showError(new Error('Please explain your reason for cancellation.'));return;}
    const confirmText=data.status==='placed'?'Submit a cancellation and refund request? The order will be cancelled and the administrator will review the refund.':'Cancel this unpaid order? This action cannot be undone.';
    if(!currentToken||!window.confirm(confirmText))return;
    cancelButton.disabled=true;
    cancelButton.textContent='Cancelling...';
    try{
     const {error}=await db.rpc('cancel_customer_order',{p_tracking_token:currentToken,p_reason:reason||null});
     if(error)throw error;
     requestInProgress=false;
     await check(currentToken);
    }catch(error){
     showError(error);
     cancelButton.disabled=false;
     cancelButton.textContent='Cancel order';
    }
   });
  }
  if(terminal&&trackingTimer){clearInterval(trackingTimer);trackingTimer=null;}
 }finally{requestInProgress=false;}
}
$('trackingEmptyAction').addEventListener('click',()=>{$('trackingToken').focus();});
$('trackForm').addEventListener('submit',async e=>{
 e.preventDefault();currentToken=$('trackingToken').value.trim();
 try{
  await check(currentToken);
  if(trackingTimer)clearInterval(trackingTimer);
  trackingTimer=setInterval(()=>{if(currentToken&&!document.hidden)check(currentToken).catch(showError);},15000);
 }catch(error){showError(error);}
});
function showError(error){$('trackMessage').textContent=error.message||'Could not retrieve order status.';$('trackMessage').hidden=false;}
try{
 const params=new URLSearchParams(location.search),query=params.get('token');
 try{localStorage.removeItem('dashExpressLastOrder');}catch(e){}
 const saved=JSON.parse(sessionStorage.getItem('dashExpressLastOrder')||'null');
 const token=query||(saved&&saved.token);
 if(query){
  try{sessionStorage.setItem('dashExpressLastOrder',JSON.stringify({token:query}));}catch(e){}
  try{history.replaceState(null,'',location.pathname);}catch(e){}
 }
 if(token){currentToken=token;$('trackingToken').value=token;if(db){check(token).catch(showError);trackingTimer=setInterval(()=>{if(currentToken)check(currentToken).catch(showError);},15000);}}
}catch(e){}
if(!db){$('trackMessage').textContent='The order tracking connection is unavailable. Refresh and try again.';$('trackMessage').hidden=false;}
})();
