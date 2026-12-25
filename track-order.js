(function(){
const db=window.vukaSupabase,$=id=>document.getElementById(id);
const labels={placed:'Awaiting merchant confirmation',accepted:'Accepted by the food business',preparing:'Being prepared',ready_for_pickup:'Ready for pickup',assigned:'Delivery driver assigned',picked_up:'Picked up by driver',in_transit:'On the way',delivered:'Delivered',cancelled:'Cancelled',failed:'Unable to complete'};
function esc(v){return String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
let trackingTimer=null;let currentToken=null;
async function check(token){
 $('trackMessage').hidden=true;
 const {data,error}=await db.rpc('get_customer_order_status',{p_tracking_token:token});
 if(error)throw error;
 if(!data)throw new Error('No order was found for that tracking code. Check the code and try again.');
 $('trackResult').innerHTML='<h2>Order #'+esc(data.order_number)+'</h2><section class="delivery-pin-panel"><span class="pin-eyebrow">DELIVERY CONFIRMATION PIN</span><strong class="delivery-pin-value">'+esc(data.delivery_pin||'Not available')+'</strong><p>Show this PIN to your driver when they hand over your order. You can return to this tracking page if you need to check it again.</p></section><dl><div><dt>Food business</dt><dd>'+esc(data.store_name)+'</dd></div><div><dt>Status</dt><dd>'+esc(labels[data.status]||data.status)+'</dd></div><div><dt>Order total</dt><dd>R'+(Number(data.total_cents||0)/100).toFixed(2)+'</dd></div><div><dt>Last updated</dt><dd>'+esc(new Date(data.updated_at).toLocaleString())+'</dd></div></dl><h3>Items</h3><ul class="track-items">'+(data.items||[]).map(i=>'<li>'+esc(i.quantity)+' × '+esc(i.name)+'</li>').join('')+'</ul>';
 $('trackResult').hidden=false;
}
$('trackForm').addEventListener('submit',async e=>{e.preventDefault();currentToken=$('trackingToken').value.trim();try{await check(currentToken);if(trackingTimer)clearInterval(trackingTimer);trackingTimer=setInterval(()=>{if(currentToken)check(currentToken).catch(()=>{});},15000);}catch(error){$('trackMessage').textContent=error.message||'Could not retrieve order status.';$('trackMessage').hidden=false;}});
try{
 const params=new URLSearchParams(location.search),query=params.get('token');
 const saved=JSON.parse(localStorage.getItem('dashExpressLastOrder')||'null');
 const token=query||(saved&&saved.token);
 if(token){currentToken=token;$('trackingToken').value=token;if(db){check(token).catch(error=>{$('trackMessage').textContent=error.message;$('trackMessage').hidden=false;});trackingTimer=setInterval(()=>{if(currentToken)check(currentToken).catch(()=>{});},15000);}}
}catch(e){}
if(!db){$('trackMessage').textContent='The order tracking connection is unavailable. Refresh and try again.';$('trackMessage').hidden=false;}
})();