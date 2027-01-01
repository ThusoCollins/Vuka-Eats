(function(){
const db=window.vukaSupabase;
const $=id=>document.getElementById(id);
let session=null,workspace=null,refreshTimer=null,busy=false;
const money=cents=>'R '+(Number(cents||0)/100).toFixed(2);
const esc=value=>String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
function message(text,error=false){$('workspaceMessage').textContent=text||'';$('workspaceMessage').className='driver-message'+(error?' error':'');}
function loginMessage(text,error=false){$('loginMessage').textContent=text||'';$('loginMessage').className='driver-message'+(error?' error':'');}
function toast(text){const el=$('toast');el.textContent=text;el.classList.add('show');clearTimeout(toast.timer);toast.timer=setTimeout(()=>el.classList.remove('show'),2600);}
function statusLabel(status){return ({ready_for_pickup:'Ready for pickup',assigned:'Driver assigned',picked_up:'Picked up',in_transit:'On the way',delivered:'Delivered'})[status]||status;}
function nextStep(status){return ({assigned:{next:'picked_up',label:'Confirm pickup'},picked_up:{next:'in_transit',label:'Start delivery'},in_transit:{next:'delivered',label:'Verify PIN & complete delivery'}})[status]||null;}
function itemSummary(items){return (items||[]).map(i=>esc(i.quantity)+' × '+esc(i.name)).join(', ');}
function renderOrder(order,active){
 const step=active?nextStep(order.status):null;
 const actions=active&&step?'<button class="primary-button" data-update="'+esc(step.next)+'" data-id="'+esc(order.id)+'">'+step.label+'</button>':'';
 return '<article class="assignment-card"><div class="assignment-top"><div><div class="order-id">ORDER #'+esc(order.order_number)+'</div><strong>'+esc(order.store_name||'Food business')+'</strong></div><div class="order-price">'+money(order.driver_earning_cents)+' driver earning</div></div><div class="route"><div class="route-rail"><i></i><b></b><i></i></div><div class="route-details"><strong>Pickup</strong><span>'+esc(order.store_address||'Address not provided')+'</span><div style="height:13px"></div><strong>Drop-off: '+esc(order.customer_name||'Customer')+'</strong><span>'+esc(order.delivery_address||'Address not provided')+(order.delivery_area?' · '+esc(order.delivery_area):'')+'</span>'+(order.customer_phone?'<span>Customer phone: '+esc(order.customer_phone)+'</span>':'')+(order.delivery_instructions?'<span>Instructions: '+esc(order.delivery_instructions)+'</span>':'')+'</div></div><p class="driver-order-items">'+itemSummary(order.items)+'</p><div class="assignment-meta"><span class="meta-chip">'+esc(statusLabel(order.status))+'</span></div><div class="card-actions">'+(active?actions:'<button class="primary-button" data-accept="'+esc(order.id)+'" '+(!workspace.driver.is_available?'disabled':'')+'>Accept delivery</button>')+'</div></article>';
}
function render(){
 if(!workspace)return;
 const d=workspace.driver;
 $('availabilityToggle').checked=!!d.is_available;
 $('availabilityLabel').textContent=d.is_available?'Currently online':'Currently offline';
 $('availabilityLabel').className='status-dot '+(d.is_available?'online':'offline');
 $('vehicleDisplay').textContent=d.vehicle_type||'Not provided';
 $('registrationDisplay').textContent=d.registration_plate||'Not provided';
 $('driverName').textContent=session?.user?.user_metadata?.full_name||session?.user?.email||'Approved driver';
 const queue=workspace.queue||[],active=workspace.active||[],history=workspace.history||[];
 $('queueCount').textContent=queue.length+' available';
 $('activeCount').textContent=active.length;
 $('deliveriesToday').textContent=history.length;
 $('earningsTotal').textContent=money(history.reduce((sum,o)=>sum+Number(o.driver_earning_cents||0),0));
 $('assignmentList').innerHTML=queue.length?queue.map(o=>renderOrder(o,false)).join(''):'<div class="empty-state">No deliveries are waiting for a driver in your service area. Keep this page open while you are online.</div>';
 if(active.length){
  $('assignmentList').insertAdjacentHTML('afterbegin','<div class="active-delivery-heading">Your active delivery</div>'+active.map(o=>renderOrder(o,true)).join(''));
 }
 $('historyList').innerHTML=history.length?history.map(o=>'<div class="history-item"><div><strong>Order #'+esc(o.order_number)+' · '+esc(o.store_name)+'</strong><span>'+esc(o.delivery_address||'')+' · '+esc(o.delivered_at?new Date(o.delivered_at).toLocaleString():'Delivered')+'</span></div><span class="history-amount">'+money(o.driver_earning_cents)+' driver earning</span></div>').join(''):'<div class="empty-state">Completed deliveries will appear here.</div>';
}
async function loadWorkspace(silent=false){
 if(!session||busy)return false;
 const {data,error}=await db.rpc('driver_get_workspace');
 if(error){if(!silent)message(error.message,true);if(!silent)throw error;return false;}
 workspace=data;
 render();
 if(!silent)message('Your delivery workspace is up to date.');
 return true;
}
async function enterWorkspace(currentSession){
 session=currentSession;
 try{
  const {data:account,error:accountError}=await db.from('users').select('role,is_active').eq('id',session.user.id).single();
  if(accountError)throw accountError;
  if(!account||account.role!=='driver'||account.is_active!==true){
   await db.auth.signOut();
   await leaveWorkspace('This Dash Express driver account is suspended or is not authorised for driver access. Contact platform administration if you believe this is an error.');
   return;
  }
  $('loginPanel').hidden=true;$('dashboard').hidden=false;$('signOut').hidden=false;
  await loadWorkspace();
 }catch(error){
  await db.auth.signOut();
  await leaveWorkspace(error.message||'This account cannot access the driver workspace.');
  return;
 }
 if(refreshTimer)clearInterval(refreshTimer);
 refreshTimer=setInterval(()=>{if(!document.hidden)loadWorkspace(true);},15000);
}
async function leaveWorkspace(text=''){
 if(refreshTimer)clearInterval(refreshTimer);
 refreshTimer=null;session=null;workspace=null;
 $('dashboard').hidden=true;$('loginPanel').hidden=false;$('signOut').hidden=true;
 if(text)loginMessage(text);
}
$('loginForm').addEventListener('submit',async e=>{
 e.preventDefault();const button=e.currentTarget.querySelector('button[type="submit"]');button.disabled=true;loginMessage('Signing in...');
 try{
  const {data,error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});
  if(error)throw error;
  await enterWorkspace(data.session);
 }catch(error){await db.auth.signOut();loginMessage(error.message||'Could not sign in.',true);}
 finally{button.disabled=false;}
});
$('signOut').addEventListener('click',async()=>{await db.auth.signOut();await leaveWorkspace('You have signed out.');});
$('availabilityToggle').addEventListener('change',async e=>{
 const requested=e.target.checked;e.target.disabled=true;
 try{
  const {error}=await db.rpc('driver_set_availability',{p_is_available:requested});
  if(error)throw error;
  await loadWorkspace(true);toast(requested?'You are now online.':'You are now offline.');
 }catch(error){e.target.checked=!requested;message(error.message,true);}
 finally{e.target.disabled=false;}
});
$('assignmentList').addEventListener('click',async e=>{
 const accept=e.target.closest('[data-accept]'),update=e.target.closest('[data-update]');
 if(!accept&&!update)return;
 const button=accept||update;if(button.disabled)return;button.disabled=true;
 try{
  let result;
  if(accept)result=await db.rpc('driver_accept_delivery',{p_order_id:accept.dataset.accept});
  else if(update.dataset.update==='delivered'){
   const pin=window.prompt('Ask the customer for their six-digit delivery PIN, then enter it here:');
   if(pin===null){button.disabled=false;return;}
   if(!/^[0-9]{6}$/.test(pin.trim()))throw new Error('Enter the six-digit PIN provided by the customer.');
   result=await db.rpc('driver_verify_delivery_pin',{p_order_id:update.dataset.id,p_pin:pin.trim()});
  }else{
   result=await db.rpc('driver_update_delivery_status',{p_order_id:update.dataset.id,p_new_status:update.dataset.update,p_note:null});
  }
  if(result.error)throw result.error;
  if(update&&update.dataset.update==='delivered'&&result.data!==true)throw new Error('The customer PIN is incorrect. Check it with the customer. Five incorrect attempts will lock verification.');
  await loadWorkspace(true);toast(accept?'Delivery accepted.':update.dataset.update==='delivered'?'Delivery completed.':'Delivery status updated.');
 }catch(error){message(error.message,true);button.disabled=false;}
});
db.auth.onAuthStateChange(async(event,currentSession)=>{
 if(event==='SIGNED_OUT'){await leaveWorkspace('Your session has ended. Please sign in again.');}
});
if(!db){loginMessage('The database connection could not be initialised. Reload and try again.',true);}
else db.auth.getSession().then(({data,error})=>{
 if(error){loginMessage(error.message,true);return;}
 if(data.session)enterWorkspace(data.session);
});
})();