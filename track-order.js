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
function renderPaymentPanel(data){
 if(data.payment_method!=='eft_manual')return '';
 if(data.payment_status==='paid'){
  return '<section class="eft-payment-panel paid"><strong>Payment verified</strong><p>Dash Express has verified your EFT payment. Your order has been released to the food business.</p>'+(data.bank_statement_reference?'<p>Bank reference: '+esc(data.bank_statement_reference)+'</p>':'')+'</section>';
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
   pinPanel+
   renderTimeline(data)+
   '<dl><div><dt>Food business</dt><dd>'+esc(data.store_name)+'</dd></div><div><dt>Current status</dt><dd>'+esc(labels[data.status]||data.status)+'</dd></div><div><dt>Order total</dt><dd>'+money(data.total_cents)+'</dd></div><div><dt>Last updated</dt><dd>'+esc(date(data.updated_at))+'</dd></div></dl>'+
   '<h3>Items</h3><ul class="track-items">'+(data.items||[]).map(i=>'<li>'+esc(i.quantity)+' × '+esc(i.name)+'</li>').join('')+'</ul>'+
   (['pending_payment','placed'].includes(data.status)?'<div class="track-cancel-wrap"><p>'+(data.status==='pending_payment'?'Your EFT payment has not yet been verified. You can cancel this order here.':'Your order has not yet been accepted by the food business. You can cancel it here.')+'</p><button id="cancelOrderButton" class="secondary-button" type="button">Cancel order</button></div>':'');
  $('trackResult').hidden=false;
  $('trackMessage').hidden=true;
  const cancelButton=$('cancelOrderButton');
  if(cancelButton){
   cancelButton.addEventListener('click',async()=>{
    if(!currentToken||!window.confirm('Cancel this order? This action cannot be undone.'))return;
    cancelButton.disabled=true;
    cancelButton.textContent='Cancelling...';
    try{
     const {error}=await db.rpc('cancel_customer_order',{p_tracking_token:currentToken});
     if(error)throw error;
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
$('trackForm').addEventListener('submit',async e=>{
 e.preventDefault();currentToken=$('trackingToken').value.trim();
 try{
  await check(currentToken);
  if(trackingTimer)clearInterval(trackingTimer);
  trackingTimer=setInterval(()=>{if(currentToken)check(currentToken).catch(showError);},15000);
 }catch(error){showError(error);}
});
function showError(error){$('trackMessage').textContent=error.message||'Could not retrieve order status.';$('trackMessage').hidden=false;}
try{
 const params=new URLSearchParams(location.search),query=params.get('token');
 const saved=JSON.parse(localStorage.getItem('dashExpressLastOrder')||'null');
 const token=query||(saved&&saved.token);
 if(token){currentToken=token;$('trackingToken').value=token;if(db){check(token).catch(showError);trackingTimer=setInterval(()=>{if(currentToken)check(currentToken).catch(showError);},15000);}}
}catch(e){}
if(!db){$('trackMessage').textContent='The order tracking connection is unavailable. Refresh and try again.';$('trackMessage').hidden=false;}
})();
