(function(){
const db=window.vukaSupabase;
const $=id=>document.getElementById(id);
const labels={placed:'Order placed',accepted:'Accepted by food business',preparing:'Being prepared',ready_for_pickup:'Ready for pickup',assigned:'Driver assigned',picked_up:'Picked up by driver',in_transit:'On the way',delivered:'Delivered',cancelled:'Cancelled',failed:'Unable to complete'};
let currentUser=null;
let refreshTimer=null;
let profileLatitude=null,profileLongitude=null,profileAddressOriginal='',profileAreaOriginal='';
let authMode='signin';
function setAuthMode(mode){
 authMode=mode;
 const creating=mode==='signup';
 $('nameField').hidden=!creating;
 $('phoneField').hidden=!creating;
 $('fullName').required=creating;
 $('phone').required=creating;
 $('password').autocomplete=creating?'new-password':'current-password';
 $('password').minLength=creating?8:1;
 $('signInButton').textContent=creating?'Create account':'Sign in';
 $('toggleAuthMode').textContent=creating?'I already have an account':'Create an account';
 $('loginPanel').querySelector('h1').textContent=returnToCheckout()?(creating?'Create an account to continue':'Sign in to continue checkout'):(creating?'Create your customer account':'Sign in to your account');
 $('loginPanel').querySelector('.muted').textContent=creating?'Create an account to keep track of your orders and delivery updates.':'View your orders, delivery progress and order updates in one place.';
 const checkoutHelp=$('accountHelp');
 if(checkoutHelp){
  checkoutHelp.hidden=!returnToCheckout();
  checkoutHelp.textContent='After signing in, you will return to checkout. Your basket will be kept.';
 }
 setMessage('loginMessage','');
}
function esc(value){return String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function money(cents){return 'R'+(Number(cents||0)/100).toFixed(2);}
function date(value){const d=new Date(value);return Number.isNaN(d.getTime())?'Date unavailable':d.toLocaleString();}
function setMessage(id,message,isError=false){const el=$(id);el.textContent=message||'';el.classList.toggle('error',isError);}
function showAccount(user){currentUser=user;$('loginPanel').hidden=true;$('accountPanel').hidden=false;$('accountEmail').textContent=user.email||'Signed-in customer';showSection('details');startAutoRefresh();loadProfile();}
function returnToCheckout(){return new URLSearchParams(window.location.search).get('return')==='checkout';}
function continueCheckout(){window.location.replace('index.html?checkout=account');}
function showSection(name){
 document.querySelectorAll('.customer-nav-item').forEach(button=>button.classList.toggle('active',button.dataset.section===name));
 $('detailsSection').hidden=name!=='details';
 $('ordersSection').hidden=name!=='orders';
 $('updatesSection').hidden=name!=='updates';
 if(name==='orders')loadOrders();
 if(name==='updates')loadNotifications();
}
function showLogin(){currentUser=null;stopAutoRefresh();$('accountPanel').hidden=true;$('loginPanel').hidden=false;}
function renderNotifications(notifications){
 const list=$('notificationList');
 const rows=Array.isArray(notifications)?notifications:[];
 const grouped=new Map();
 rows.forEach(item=>{
  const key=String(item.order_number||'unknown');
  if(!grouped.has(key))grouped.set(key,[]);
  grouped.get(key).push(item);
 });
 const orders=[...grouped.entries()].map(([orderNumber,events])=>{
  events.sort((a,b)=>new Date(b.created_at)-new Date(a.created_at));
  return {orderNumber,events,latest:events[0]};
 }).sort((a,b)=>new Date(b.latest.created_at)-new Date(a.latest.created_at));
 $('updatesCount').textContent=orders.length+' order'+(orders.length===1?'':'s');
 if(!orders.length){list.innerHTML='<p class="empty-state compact">No order updates yet. Updates will appear here as your orders progress.</p>';return;}
 list.innerHTML=orders.map(order=>{
  const latest=order.latest;
  const latestStatus=labels[latest.status]||'Order updated';
  const eventRows=order.events.map(item=>{
   const message=labels[item.status]||'Order updated';
   return '<li class="order-update-event"><span class="update-event-marker"></span><div><strong>'+esc(message)+'</strong><time>'+esc(date(item.created_at))+'</time></div></li>';
  }).join('');
  return '<article class="order-update-card">'+
   '<div class="order-update-head"><div><span class="order-update-number">ORDER #'+esc(order.orderNumber)+'</span><h3>'+esc(latest.store_name||'Food business')+'</h3><p>Latest update: '+esc(date(latest.created_at))+'</p></div><span class="order-update-status">'+esc(latestStatus)+'</span></div>'+
   '<details class="order-update-details"><summary>View '+order.events.length+' update'+(order.events.length===1?'':'s')+' for this order</summary><ol class="order-update-timeline">'+eventRows+'</ol></details>'+
  '</article>';
 }).join('');
}
function renderOrders(orders){
 const list=$('orderList');
 if(!Array.isArray(orders)||!orders.length){list.innerHTML='<div class="empty-state"><strong>No account orders yet.</strong><br/>Orders placed while signed in will appear here. Guest orders remain available through their tracking code.</div>';return;}
 list.innerHTML=orders.map(order=>{
  const token=order.tracking_token;
  const items=Array.isArray(order.items)?order.items:[];
  const status=labels[order.status]||order.status||'Status unavailable';
  const trackUrl=token?'track-order.html?token='+encodeURIComponent(token):'track-order.html';
  const pin=order.delivery_pin&&['assigned','picked_up','in_transit'].includes(order.status)
   ?'<div class="pin-box"><span>DELIVERY CONFIRMATION PIN</span><strong>'+esc(order.delivery_pin)+'</strong><small>Show this PIN to the driver when your order is handed over.</small></div>'
   :(['placed','accepted','preparing','ready_for_pickup'].includes(order.status)?'<div class="pin-box pin-pending"><span>DELIVERY CONFIRMATION PIN</span><small>Your PIN will appear here once a driver accepts your delivery.</small></div>':'');
  return '<article class="order-card">'+
   '<div class="order-card-head"><div class="order-summary-main"><h2>Order #'+esc(order.order_number)+'</h2><div class="order-date">'+esc(date(order.created_at))+'</div><div class="muted">'+esc(order.store_name||'Food business')+'</div></div><span class="status '+(order.status==='cancelled'||order.status==='failed'?'cancelled':'')+'">'+esc(status)+'</span></div>'+
   '<div class="order-compact-bottom"><strong class="order-total">'+money(order.total_cents)+'</strong><a class="track-link" href="'+trackUrl+'">Track order</a></div>'+
   '<details class="order-details"><summary>View order details</summary>'+
   '<div class="order-meta"><div><span>Delivery area</span><strong>'+esc(order.delivery_area||'Not recorded')+'</strong></div><div><span>Delivery address</span><strong>'+esc(order.address_line||'Not recorded')+'</strong></div></div>'+
   pin+
   '<strong class="order-items-heading">Items</strong><ul class="order-items">'+items.map(item=>'<li>'+esc(item.quantity)+' × '+esc(item.name)+' · '+money(item.line_total_cents)+'</li>').join('')+'</ul>'+
   '</details>'+
  '</article>';
 }).join('');
}
async function loadProfile(){
 if(!db||!currentUser)return;
 const button=$('saveProfile');
 button.disabled=true;
 try{
  const {data,error}=await db.rpc('get_my_customer_profile');
  if(error)throw error;
  const profile=data||{};
  $('profileFullName').value=profile.full_name||currentUser.user_metadata?.full_name||'';
  $('profilePhone').value=profile.phone||currentUser.user_metadata?.phone||'';
  $('profileEmail').value=profile.email||currentUser.email||'';
  $('profileArea').value=profile.delivery_area||'';
  $('profileAddress').value=profile.address_line||'';
  $('profileGate').value=profile.gate_number||'';
  profileLatitude=profile.latitude??null;
  profileLongitude=profile.longitude??null;
  profileAddressOriginal=profile.address_line||'';
  profileAreaOriginal=profile.delivery_area||'';
  setMessage('profileMessage','');
 }catch(error){
  console.error('Customer profile load failed:',error);
  setMessage('profileMessage',error.message||'Your saved details could not be loaded.',true);
 }finally{button.disabled=false;}
}
$('profileForm').addEventListener('submit',async event=>{
 event.preventDefault();
 if(!currentUser)return;
 const button=$('saveProfile');
 button.disabled=true;button.textContent='Saving details…';
 setMessage('profileMessage','');
 try{
  const {data,error}=await db.rpc('save_my_customer_profile',{
   p_full_name:$('profileFullName').value.trim(),
   p_phone:$('profilePhone').value.trim(),
   p_address_line:$('profileAddress').value.trim()||null,
   p_gate_number:$('profileGate').value.trim()||null,
   p_delivery_area:$('profileArea').value.trim()||null,
   p_latitude:($('profileAddress').value.trim()!==profileAddressOriginal||$('profileArea').value.trim()!==profileAreaOriginal)?null:profileLatitude,
   p_longitude:($('profileAddress').value.trim()!==profileAddressOriginal||$('profileArea').value.trim()!==profileAreaOriginal)?null:profileLongitude
  });
  if(error)throw error;
  const locationChanged=$('profileAddress').value.trim()!==profileAddressOriginal||$('profileArea').value.trim()!==profileAreaOriginal;
  if(locationChanged){profileLatitude=null;profileLongitude=null;}
  profileAddressOriginal=$('profileAddress').value.trim();
  profileAreaOriginal=$('profileArea').value.trim();
  const savedArea=$('profileArea').value.trim();
  if(savedArea){
   try{localStorage.setItem('dashExpressDeliveryAddress',JSON.stringify({area:savedArea,latitude:profileLatitude,longitude:profileLongitude,updatedAt:new Date().toISOString()}));}catch(e){}
  }
  const newEmail=$('profileEmail').value.trim();
  if(newEmail&&newEmail.toLowerCase()!==(currentUser.email||'').toLowerCase()){
   const {error:emailError}=await db.auth.updateUser({email:newEmail});
   if(emailError)throw emailError;
   setMessage('profileMessage','Your details have been saved. A confirmation link has been sent to the new email address. Your sign-in email will change after you confirm it.');
  }else{
   setMessage('profileMessage','Your details have been saved.');
  }
 }catch(error){
  console.error('Customer profile save failed:',error);
  setMessage('profileMessage',error.message||'Your details could not be saved.',true);
 }finally{button.disabled=false;button.textContent='Save my details';}
});
async function loadNotifications(){
 if(!db||!currentUser)return;
 try{
  const {data,error}=await db.rpc('get_my_customer_notifications');
  if(error)throw error;
  renderNotifications(data||[]);
 }catch(error){
  console.error('Customer order updates failed:',error);
  $('notificationList').innerHTML='<p class="empty-state compact">Order updates could not be loaded. Use Refresh to try again.</p>';
 }
}
async function loadOrders(){
 if(!db||!currentUser){setMessage('accountMessage','The account service is unavailable. Refresh and try again.',true);return;}
 $('refreshOrders').disabled=true;
 $('orderList').innerHTML='<p class="empty-state">Loading your orders…</p>';
 setMessage('accountMessage','');
 try{
  const {data,error}=await db.rpc('get_my_customer_orders');
  if(error)throw error;
  renderOrders(data||[]);
 }catch(error){
  console.error('Customer order history failed:',error);
  $('orderList').innerHTML='<p class="empty-state">Your order history could not be loaded. Please refresh and try again.</p>';
  setMessage('accountMessage',error.message||'Could not load your orders.',true);
 }finally{$('refreshOrders').disabled=false;}
}
function startAutoRefresh(){stopAutoRefresh();refreshTimer=setInterval(()=>{if(!currentUser||document.hidden)return;const active=document.querySelector('.customer-nav-item.active')?.dataset.section;if(active==='orders')loadOrders();else if(active==='updates')loadNotifications();},15000);}
function stopAutoRefresh(){if(refreshTimer){clearInterval(refreshTimer);refreshTimer=null;}}
$('toggleAuthMode').addEventListener('click',()=>setAuthMode(authMode==='signin'?'signup':'signin'));
$('loginForm').addEventListener('submit',async event=>{
 event.preventDefault();
 const button=$('signInButton');
 button.disabled=true;button.textContent=authMode==='signup'?'Creating account…':'Signing in…';setMessage('loginMessage','');
 try{
  if(!db)throw new Error('The account service is unavailable. Refresh and try again.');
  let data,error;
  if(authMode==='signup'){
   ({data,error}=await db.auth.signUp({email:$('email').value.trim(),password:$('password').value,options:{data:{full_name:$('fullName').value.trim(),phone:$('phone').value.trim()}}}));
  }else{
   ({data,error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value}));
  }
  if(error)throw error;
  if(authMode==='signup'&&!data.session){
   setMessage('loginMessage','Your account has been created. Check your email to confirm it, then return here to sign in.');
   return;
  }
  const {data:isCustomer, error:roleError}=await db.rpc('is_customer_account');
  if(roleError)throw roleError;
  if(isCustomer!==true){
   showLogin();
   setMessage('loginMessage','This account is registered for a Dash Express staff portal and cannot be used as a customer account. Use a separate customer account to access My Account or customer checkout.',true);
   return;
  }
  if(returnToCheckout()){continueCheckout();return;}
  showAccount(data.user);
 }catch(error){setMessage('loginMessage',error.message||'Account access failed.',true);}
 finally{button.disabled=false;button.textContent=authMode==='signup'?'Create account':'Sign in';}
});
document.querySelectorAll('.customer-nav-item').forEach(button=>button.addEventListener('click',()=>showSection(button.dataset.section)));
$('refreshOrders').addEventListener('click',()=>{
 const active=document.querySelector('.customer-nav-item.active')?.dataset.section||'details';
 if(active==='orders')loadOrders();
 else if(active==='updates')loadNotifications();
 else loadProfile();
});
$('signOut').addEventListener('click',async()=>{
 const {error}=await db.auth.signOut();
 if(error){setMessage('accountMessage',error.message,true);return;}
 showLogin();$('password').value='';setMessage('loginMessage','You have signed out.');
});
(async()=>{
 setAuthMode('signin');
 if(!db){setMessage('loginMessage','The account service is unavailable. Refresh and try again.',true);return;}
 const {data:{session}}=await db.auth.getSession();
 if(session?.user){
  try{
   const {data:isCustomer,error}=await db.rpc('is_customer_account');
   if(error)throw error;
   if(isCustomer!==true){
    setMessage('loginMessage','This account is registered for a Dash Express staff portal and cannot be used as a customer account. Use a separate customer account to access My Account or customer checkout.',true);
    return;
   }
   if(returnToCheckout()){continueCheckout();return;}
   showAccount(session.user);
  }catch(error){
   setMessage('loginMessage',error.message||'Customer account access could not be verified.',true);
  }
 }
})();
})();