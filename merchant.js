(function(){
const db=window.vukaSupabase,$=id=>document.getElementById(id);
let user=null,store=null,products=[],categories=[],orders=[],merchantAccounts=[],merchantStores=[];
let merchantMap=null,merchantMarker=null;
const money=cents=>'R'+(Number(cents||0)/100).toFixed(2);
function message(node,text,error=false){node.textContent=text;node.className='message'+(error?' error':'');}
function esc(value){return String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function updateMerchantCoordinates(lat,lng,pan=true){
 $('storeLatitude').value=Number(lat).toFixed(7);
 $('storeLongitude').value=Number(lng).toFixed(7);
 $('merchantLocationStatus').textContent='Restaurant location set: '+Number(lat).toFixed(5)+', '+Number(lng).toFixed(5);
 if(window.L){
  const point=[Number(lat),Number(lng)];
  if(!merchantMap){
   merchantMap=L.map('merchantStoreMap').setView(point,15);
   L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',{maxZoom:19,attribution:'© OpenStreetMap contributors'}).addTo(merchantMap);
   merchantMap.on('click',e=>updateMerchantCoordinates(e.latlng.lat,e.latlng.lng));
  }
  if(!merchantMarker)merchantMarker=L.marker(point,{draggable:true}).addTo(merchantMap);
  else merchantMarker.setLatLng(point);
  merchantMarker.off('dragend').on('dragend',()=>{const p=merchantMarker.getLatLng();updateMerchantCoordinates(p.lat,p.lng,false);});
  if(pan)merchantMap.setView(point,15);
 }
}
function initMerchantMap(){
 if(!window.L)return;
 const hasCoords=$('storeLatitude').value!==''&&$('storeLongitude').value!=='';
 const lat=Number($('storeLatitude').value),lng=Number($('storeLongitude').value);
 if(!merchantMap){
  merchantMap=L.map('merchantStoreMap').setView(hasCoords?[lat,lng]:[-29,24],hasCoords?15:5);
  L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',{maxZoom:19,attribution:'© OpenStreetMap contributors'}).addTo(merchantMap);
  merchantMap.on('click',e=>updateMerchantCoordinates(e.latlng.lat,e.latlng.lng));
 }
 if(hasCoords)updateMerchantCoordinates(lat,lng,false);
 setTimeout(()=>merchantMap.invalidateSize(),120);
}
function useMerchantGps(){
 const status=$('merchantLocationStatus');
 if(!navigator.geolocation){status.textContent='GPS is not available in this browser.';return;}
 status.textContent='Requesting location permission…';
 navigator.geolocation.getCurrentPosition(p=>updateMerchantCoordinates(p.coords.latitude,p.coords.longitude),e=>{
  status.textContent=e.code===1?'Location permission was declined.':'Could not obtain GPS location.';
 },{enableHighAccuracy:true,timeout:15000,maximumAge:60000});
}
function showLogin(text='',error=false){$('loginPanel').hidden=false;$('dashboard').hidden=true;if(text)message($('loginMessage'),text,error);}
function showDashboard(){$('loginPanel').hidden=true;$('dashboard').hidden=false;}
async function loadMerchant(currentUser){
 user=currentUser;
 const {data:account,error:accountError}=await db.from('users').select('role,is_active').eq('id',user.id).single();
 if(accountError||!account||account.is_active!==true||!['merchant_owner','merchant_staff'].includes(account.role)){
  await db.auth.signOut();
  user=null;
  showLogin('This Dash Express staff account is suspended or is not authorised for merchant access. Contact platform administration if you believe this is an error.',true);
  return;
 }
 const {data:accountAvailable,error:eligibilityError}=await db.rpc('account_type_available',{p_requested_type:'merchant'});
 if(eligibilityError){
  await db.auth.signOut();
  user=null;
  showLogin('We could not verify that this account is eligible for merchant access. Please try again later.',true);
  return;
 }
 if(accountAvailable!==true){
  await db.auth.signOut();
  user=null;
  showLogin('This account is registered for driver services and cannot be used to access the merchant dashboard. Sign in with your merchant account instead.',true);
  return;
 }
 const {data:merchantRows,error:merchantError}=await db.from('merchants').select('id,trading_name,verification_status').eq('owner_user_id',user.id);
 if(merchantError)throw merchantError;
 merchantAccounts=(merchantRows||[]).filter(m=>m.verification_status==='approved');
 if(!merchantAccounts.length){await db.auth.signOut();showLogin('No approved merchant account is linked to this account. Check your application status or contact Dash Express support.',true);return;}
 const merchantIds=merchantAccounts.map(m=>m.id);
 const {data:storeRows,error:storeError}=await db.from('stores').select('id,merchant_id,name,description,category,address,latitude,longitude,phone,is_open,is_published,publication_review_status,publication_review_notes').in('merchant_id',merchantIds).order('created_at',{ascending:true});
 if(storeError)throw storeError;
 merchantStores=storeRows||[];
 if(!merchantStores.length){showLogin('Your merchant account is approved, but no store record was found. Contact Dash Express support.',true);return;}
 const choice=$('merchantStoreChoice');
 choice.innerHTML=merchantStores.map(s=>'<option value="'+esc(s.id)+'">'+esc(s.name)+'</option>').join('');
 $('addStoreLink').hidden=merchantStores.length>=3;
 showDashboard();
 await activateStore(merchantStores[0].id);
}
async function activateStore(storeId){
 store=merchantStores.find(s=>s.id===storeId);
 if(!store)return;
 orders=[];
 $('merchantStoreChoice').value=store.id;
 const merchant=merchantAccounts.find(m=>m.id===store.merchant_id)||merchantAccounts[0];
 $('storeHeading').textContent=store.name;
 $('storeSubheading').textContent=(merchant.trading_name||merchant.legal_name||'Merchant account')+' · Manage this store';
 $('publishStatus').textContent=store.is_published?'Published':'Not published yet';
 $('openStatus').textContent=store.is_open?'Open':'Closed';
 $('storeOpen').checked=!!store.is_open;
 const reviewBox=$('publicationReviewMessage');reviewBox.hidden=false;
 if(store.publication_review_status==='changes_requested'){message(reviewBox,'Changes requested by Dash Express: '+(store.publication_review_notes||'Please review your store details and menu.'));}
 else if(store.is_published){message(reviewBox,'Your store has passed review and is published on the marketplace.');}
 else{message(reviewBox,'Your store is not yet visible to customers. Complete your store details and menu, then Dash Express will review it before publication.');}
 const f=$('storeForm');['name','category','description','address','phone'].forEach(k=>{f.elements[k].value=store[k]||'';});
 $('storeLatitude').value=store.latitude??'';
 $('storeLongitude').value=store.longitude??'';
 $('merchantLocationStatus').textContent=store.latitude!=null&&store.longitude!=null?'Restaurant location saved.':'Restaurant location not configured. Set it before requesting new delivery areas.';
 if(merchantMap){merchantMap.remove();merchantMap=null;merchantMarker=null;}
 await Promise.all([loadCategories(),loadProducts(),loadOrders(),loadServiceAreas(),loadMerchantNotifications()]);
}
async function loadCategories(){const {data,error}=await db.from('product_categories').select('id,name').order('name');if(error)throw error;categories=data||[];$('productCategory').innerHTML='<option value="">Choose a category</option>'+categories.map(c=>'<option value="'+esc(c.id)+'">'+esc(c.name)+'</option>').join('');}
async function loadProducts(){const {data,error}=await db.from('products').select('id,name,description,category_id,price_cents,image_url,is_available,stock_quantity').eq('store_id',store.id).order('created_at',{ascending:false});if(error)throw error;products=data||[];renderProducts();renderOverview();}
function renderOverview(){
 const total=products.length,available=products.filter(p=>p.is_available).length;
 $('overviewPublish').textContent=store&&store.is_published?'Published':'Not published';
 $('overviewOpen').textContent=store&&store.is_open?'Open':'Closed';
 $('overviewProducts').textContent=String(total);
 $('overviewAvailable').textContent=String(available);
 $('overviewGuidance').textContent=store&&store.is_published?'Your store is published on the marketplace. Keep your menu and store details up to date.':'Your store is not yet visible to customers. Complete your store details and menu so Dash Express can review it.';
}
function renderProducts(){const q=$('productSearch').value.trim().toLowerCase(),list=products.filter(p=>(p.name+' '+(p.description||'')).toLowerCase().includes(q));$('productList').innerHTML=list.length?list.map(p=>{const c=categories.find(x=>x.id===p.category_id);return '<article class="product-card">'+(p.image_url?'<img src="'+esc(p.image_url)+'" alt="">':'<div class="image-placeholder">No image</div>')+'<div class="product-info"><strong>'+esc(p.name)+'</strong><p>'+esc(c?c.name:'Uncategorised')+' · '+(p.is_available?'Available':'Unavailable')+(p.stock_quantity===null?'':' · '+p.stock_quantity+' in stock')+'</p><span class="product-meta">'+money(p.price_cents)+'</span></div><div class="product-actions"><button class="action" data-edit="'+p.id+'">Edit</button><button class="action" data-toggle="'+p.id+'">'+(p.is_available?'Pause':'Activate')+'</button><button class="action danger" data-delete="'+p.id+'">Delete</button></div></article>';}).join(''):'<div class="empty">'+(products.length?'No menu items match your search.':'Your menu is empty. Add your first menu item to get started.')+'</div>';document.querySelectorAll('[data-edit]').forEach(b=>b.onclick=()=>openProduct(products.find(p=>p.id===b.dataset.edit)));document.querySelectorAll('[data-toggle]').forEach(b=>b.onclick=()=>toggleProduct(b.dataset.toggle));document.querySelectorAll('[data-delete]').forEach(b=>b.onclick=()=>deleteProduct(b.dataset.delete));}
function openProduct(p=null){const f=$('productForm');f.reset();f.elements.id.value=p?p.id:'';f.elements.name.value=p?p.name:'';f.elements.description.value=p?p.description||'':'';f.elements.category_id.value=p?p.category_id||'':'';f.elements.price.value=p?(p.price_cents/100).toFixed(2):'';f.elements.stock.value=p&&p.stock_quantity!==null?p.stock_quantity:'';f.elements.available.checked=p?p.is_available:true;$('dialogTitle').textContent=p?'Edit menu item':'Add menu item';message($('productMessage'),'');$('productDialog').showModal();}
async function saveProduct(e){e.preventDefault();const f=e.currentTarget,b=$('saveProduct');b.disabled=true;try{const fd=new FormData(f),id=fd.get('id'),price=Number(fd.get('price'));if(!Number.isFinite(price)||price<=0)throw new Error('Enter a valid price greater than zero.');let imageUrl=products.find(p=>p.id===id)?.image_url||null;const file=f.elements.image.files[0];if(file){if(file.size>5*1024*1024)throw new Error('The image must be 5 MB or smaller.');if(!['image/jpeg','image/png','image/webp'].includes(file.type))throw new Error('Use a JPG, PNG or WebP image.');const ext=file.type==='image/png'?'png':file.type==='image/webp'?'webp':'jpg',path=user.id+'/'+store.id+'/'+crypto.randomUUID()+'.'+ext;const {error:uploadError}=await db.storage.from('merchant-product-images').upload(path,file,{contentType:file.type,upsert:false});if(uploadError)throw uploadError;imageUrl=db.storage.from('merchant-product-images').getPublicUrl(path).data.publicUrl;}const payload={store_id:store.id,name:String(fd.get('name')).trim(),description:String(fd.get('description')||'').trim()||null,category_id:fd.get('category_id')||null,price_cents:Math.round(price*100),image_url:imageUrl,is_available:f.elements.available.checked,stock_quantity:f.elements.stock.value===''?null:Number(f.elements.stock.value)};const result=id?await db.from('products').update(payload).eq('id',id).eq('store_id',store.id):await db.from('products').insert(payload);if(result.error)throw result.error;$('productDialog').close();await loadProducts();message($('globalMessage'),id?'Menu item updated.':'Menu item added.');}catch(err){message($('productMessage'),err.message,true);}finally{b.disabled=false;}}
async function toggleProduct(id){const p=products.find(x=>x.id===id);if(!p)return;const {error}=await db.from('products').update({is_available:!p.is_available}).eq('id',id).eq('store_id',store.id);if(error){message($('globalMessage'),error.message,true);return;}await loadProducts();}
async function deleteProduct(id){const p=products.find(x=>x.id===id);if(!p||!confirm('Delete '+p.name+' from your menu?'))return;const {error}=await db.from('products').delete().eq('id',id).eq('store_id',store.id);if(error){message($('globalMessage'),error.message,true);return;}await loadProducts();message($('globalMessage'),'Menu item deleted.');}

let serviceAreas=[];
let merchantNotifications=[];
function areaStatusLabel(status){return ({active:'Active',pending_approval:'Awaiting approval',suspended_pending_review:'Suspended · awaiting review',restricted_by_admin:'Restricted by administrator',rejected:'Not approved',removed:'Removed'})[status]||status;}
function renderServiceAreas(){
 const choice=$('serviceAreaChoice');
 const unavailable=new Set(['active','pending_approval','suspended_pending_review','restricted_by_admin']);
 const options=serviceAreas.filter(a=>a.area_enabled&&a.is_eligible!==false&&!unavailable.has(a.status));
 choice.innerHTML='<option value="">Choose an available area</option>'+options.map(a=>'<option value="'+esc(a.area_id)+'">'+esc(a.area_name)+' · '+money(a.delivery_fee_cents)+'</option>').join('');
 const list=$('serviceAreaList');
 if(!serviceAreas.length){list.innerHTML='<div class="empty">No delivery areas are configured yet. Contact platform administration.</div>';return;}
 list.innerHTML=serviceAreas.map(a=>{
  const status=a.status||'Not requested';
  const canSuspend=status==='active';
  const detail=(a.distance_km!=null?'<p class="muted">Approx. straight-line distance: '+esc(a.distance_km)+' km</p>':'')+(a.review_note?'<p class="muted">Review note: '+esc(a.review_note)+'</p>':'')+(a.is_excluded?'<p class="muted">This area is excluded by platform administration.</p>':'');
  return '<article class="product-card" style="grid-template-columns:minmax(0,1fr) auto"><div class="product-info"><strong>'+esc(a.area_name)+'</strong><p>'+money(a.delivery_fee_cents)+' delivery fee · '+(a.is_primary?'Primary area · ':'')+(a.area_enabled?'Area enabled':'Area currently unavailable')+'</p><span class="product-meta">'+esc(areaStatusLabel(status))+'</span>'+detail+'</div><div class="product-actions">'+(canSuspend?'<button class="action danger" data-suspend-area="'+esc(a.area_id)+'">Suspend area</button>':'')+'</div></article>';
 }).join('');
 list.querySelectorAll('[data-suspend-area]').forEach(button=>button.addEventListener('click',()=>suspendServiceArea(button.dataset.suspendArea,button)));
}
async function loadServiceAreas(){
 const {data,error}=await db.rpc('merchant_get_store_service_areas',{p_store_id:store.id});
 if(error){message($('serviceAreaMessage'),'Could not load delivery areas: '+error.message,true);return;}
 serviceAreas=Array.isArray(data)?data:[];
 renderServiceAreas();
}
async function requestServiceArea(event){
 event.preventDefault();
 const areaId=$('serviceAreaChoice').value;
 if(!areaId)return;
 const button=event.currentTarget.querySelector('button[type=submit]');
 button.disabled=true;
 try{
  const {error}=await db.rpc('merchant_request_service_area',{p_store_id:store.id,p_delivery_area_fee_id:areaId});
  if(error)throw error;
  message($('serviceAreaMessage'),'Delivery-area request submitted. The area will become available only after administrator approval.');
  await loadServiceAreas();
 }catch(err){message($('serviceAreaMessage'),err.message,true);}
 finally{button.disabled=false;}
}
async function suspendServiceArea(areaId,button){
 const area=serviceAreas.find(a=>a.area_id===areaId);
 if(!area)return;
 const reason=prompt('Optional reason for suspending '+area.area_name+':');
 if(reason===null)return;
 if(!confirm('Suspend '+area.area_name+' immediately? New orders from this area will be blocked. Existing accepted or in-progress orders will not be cancelled. Dash Express administrators will be notified.'))return;
 button.disabled=true;
 try{
  const {error}=await db.rpc('merchant_suspend_service_area',{p_store_id:store.id,p_delivery_area_fee_id:areaId,p_reason:reason.trim()||null});
  if(error)throw error;
  message($('serviceAreaMessage'),area.area_name+' is suspended. New orders from this area are blocked and administrators have been notified.');
  await Promise.all([loadServiceAreas(),loadMerchantNotifications()]);
 }catch(err){message($('serviceAreaMessage'),err.message,true);button.disabled=false;}
}
async function loadMerchantNotifications(){
 const list=$('merchantNotificationList');
 const {data,error}=await db.rpc('merchant_get_notifications');
 if(error){list.innerHTML='<div class="empty">Could not load notifications: '+esc(error.message)+'</div>';return;}
 merchantNotifications=Array.isArray(data)?data:[];
 list.innerHTML=merchantNotifications.length?merchantNotifications.map(n=>'<article class="product-card" style="grid-template-columns:minmax(0,1fr) auto"><div class="product-info"><strong>'+esc(n.title)+'</strong><p>'+esc(n.message)+'</p><span class="product-meta">'+esc(new Date(n.created_at).toLocaleString())+(n.read_at?' · Read':' · Unread')+'</span></div><div class="product-actions">'+(!n.read_at?'<button class="action" data-read-merchant-notification="'+esc(n.id)+'">Mark as read</button>':'')+'</div></article>').join(''):'<div class="empty">No notifications yet.</div>';
 list.querySelectorAll('[data-read-merchant-notification]').forEach(button=>button.addEventListener('click',async()=>{button.disabled=true;const {error}=await db.rpc('merchant_mark_notification_read',{p_notification_id:button.dataset.readMerchantNotification});if(error){button.disabled=false;message($('globalMessage'),error.message,true);return;}await loadMerchantNotifications();}));
}

$('loginForm').addEventListener('submit',async e=>{e.preventDefault();const b=e.currentTarget.querySelector('button');b.disabled=true;try{const {data,error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});if(error)throw error;await loadMerchant(data.user);}catch(err){showLogin(err.message,true);}finally{b.disabled=false;}});
$('merchantStoreChoice').addEventListener('change',e=>activateStore(e.target.value).catch(err=>message($('globalMessage'),err.message,true)));
$('signOut').onclick=async()=>{await db.auth.signOut();user=null;store=null;showLogin('You have signed out.');};
$('storeOpen').onchange=async e=>{const {error}=await db.from('stores').update({is_open:e.target.checked}).eq('id',store.id);if(error){e.target.checked=!e.target.checked;message($('globalMessage'),error.message,true);return;}store.is_open=e.target.checked;$('openStatus').textContent=store.is_open?'Open':'Closed';renderOverview();message($('globalMessage'),store.is_open?'Your store is marked open.':'Your store is marked closed.');};
$('storeForm').onsubmit=async e=>{e.preventDefault();const f=e.currentTarget,b=f.querySelector('button[type=submit]');b.disabled=true;try{const payload={name:f.elements.name.value.trim(),category:f.elements.category.value,description:f.elements.description.value.trim()||null,address:f.elements.address.value.trim(),phone:f.elements.phone.value.trim()||null};const {error}=await db.from('stores').update(payload).eq('id',store.id);if(error)throw error;Object.assign(store,payload);
 const lat=$('storeLatitude').value===''?null:Number($('storeLatitude').value),lng=$('storeLongitude').value===''?null:Number($('storeLongitude').value);
 if((lat===null)!==(lng===null))throw new Error('Enter both restaurant latitude and longitude.');
 if(lat!==null){const {error:locationError}=await db.rpc('merchant_update_store_location',{p_store_id:store.id,p_latitude:lat,p_longitude:lng});if(locationError)throw locationError;store.latitude=lat;store.longitude=lng;}
 else{$('merchantLocationStatus').textContent='Restaurant location not configured. New delivery-area requests will remain unavailable until it is set.';}
 $('storeHeading').textContent=store.name;await loadServiceAreas();message($('globalMessage'),'Store details saved. Delivery-area eligibility has been refreshed.');}catch(err){message($('globalMessage'),err.message,true);}finally{b.disabled=false;}};
$('merchantUseGps').addEventListener('click',useMerchantGps);
 ['storeLatitude','storeLongitude'].forEach(id=>$(id).addEventListener('change',()=>{const lat=Number($('storeLatitude').value),lng=Number($('storeLongitude').value);if($('storeLatitude').value!==''&&$('storeLongitude').value!==''&&lat>=-90&&lat<=90&&lng>=-180&&lng<=180)updateMerchantCoordinates(lat,lng);}));
 $('serviceAreaRequestForm').addEventListener('submit',requestServiceArea);$('refreshServiceAreas').onclick=loadServiceAreas;$('refreshMerchantNotifications').onclick=loadMerchantNotifications;
$('productForm').onsubmit=saveProduct;$('addProduct').onclick=()=>openProduct();$('closeDialog').onclick=()=>$('productDialog').close();$('cancelDialog').onclick=()=>$('productDialog').close();$('productSearch').oninput=renderProducts;

async function loadOrders(silent=false){
 const list=$('merchantOrderList');
 if(!list)return;
 if(!silent)list.innerHTML='<div class="empty">Loading orders…</div>';
 const {data,error}=await db.rpc('merchant_get_store_orders',{p_store_id:store.id});
 if(error){
  if(!silent)list.innerHTML='<div class="empty">Could not load orders.</div>';
  message($('ordersMessage'),error.message,true);
  return;
 }
 const incoming=Array.isArray(data)?data:[];
 const previousIds=new Set(orders.map(order=>String(order.id)));
 const newOrders=incoming.filter(order=>order.status==='placed'&&!previousIds.has(String(order.id)));
 orders=incoming;
 renderOrders();
 if(newOrders.length){
  message($('ordersMessage'),newOrders.length+' new customer order'+(newOrders.length===1?'':'s')+' received. Review the order details below.');
 }
}
function orderStatusLabel(status){
 return ({placed:'New order',accepted:'Accepted',preparing:'Preparing',ready_for_pickup:'Ready for pickup',assigned:'Driver assigned',picked_up:'Picked up',in_transit:'On the way',cancelled:'Rejected / cancelled',delivered:'Delivered'})[status]||status;
}
function orderActions(order){
 if(order.status==='placed')return '<button class="primary" data-order-action="accepted" data-order-id="'+esc(order.id)+'">Accept order</button><button class="secondary danger" data-order-action="cancelled" data-order-id="'+esc(order.id)+'">Reject</button>';
 if(order.status==='accepted')return '<button class="primary" data-order-action="preparing" data-order-id="'+esc(order.id)+'">Start preparing</button><button class="secondary danger" data-order-action="cancelled" data-order-id="'+esc(order.id)+'">Cancel order</button>';
 if(order.status==='preparing')return '<button class="primary" data-order-action="ready_for_pickup" data-order-id="'+esc(order.id)+'">Mark ready for pickup</button>';
 return '';
}
function renderOrders(){
 const list=$('merchantOrderList');
 if(!orders.length){list.innerHTML='<div class="empty">No customer orders yet. New orders will appear here when customers check out.</div>';return;}
 list.innerHTML=orders.map(order=>{
  const items=Array.isArray(order.items)?order.items:[];
  const date=order.created_at?new Date(order.created_at).toLocaleString():'';
  return '<article class="merchant-order-card"><div class="merchant-order-head"><div><strong>Order #'+esc(order.order_number)+'</strong><span>'+esc(date)+'</span></div><span class="order-status order-status-'+esc(order.status)+'">'+esc(orderStatusLabel(order.status))+'</span></div><div class="merchant-order-customer"><strong>'+esc(order.customer_name||'Customer')+'</strong><span>'+esc(order.customer_phone||'')+'</span><span>'+esc(order.address_line||'')+(order.delivery_area?' · '+esc(order.delivery_area):'')+'</span></div><ul class="merchant-order-items">'+items.map(item=>'<li><span>'+esc(item.quantity)+' × '+esc(item.name)+'</span><strong>'+money(item.line_total_cents)+'</strong></li>').join('')+'</ul><div class="merchant-order-total"><span>Food subtotal</span><strong>'+money(order.subtotal_cents)+'</strong></div>'+(order.customer_note?'<p class="order-note"><strong>Customer note:</strong> '+esc(order.customer_note)+'</p>':'')+(order.delivery_instructions?'<p class="order-note"><strong>Delivery instructions:</strong> '+esc(order.delivery_instructions)+'</p>':'')+'<div class="merchant-order-actions">'+orderActions(order)+'</div></article>';
 }).join('');
 document.querySelectorAll('[data-order-action]').forEach(button=>button.addEventListener('click',()=>updateOrderStatus(button.dataset.orderId,button.dataset.orderAction,button)));
}
async function updateOrderStatus(orderId,status,button){
 const labels={accepted:'Accepting order…',cancelled:'Updating order…',preparing:'Updating preparation…',ready_for_pickup:'Marking order ready…'};
 button.disabled=true;button.textContent=labels[status]||'Updating…';
 try{
  const {error}=await db.rpc('merchant_update_order_status',{p_order_id:orderId,p_new_status:status,p_note:null});
  if(error)throw error;
  message($('ordersMessage'),'Order status updated: '+orderStatusLabel(status)+'.');
  await loadOrders();
 }catch(error){message($('ordersMessage'),error.message,true);button.disabled=false;button.textContent='Try again';}
}
function showSection(name){
 if(name==='store')initMerchantMap();
 document.querySelectorAll('[data-section]').forEach(b=>b.classList.toggle('active',b.dataset.section===name));
 $('overviewSection').hidden=name!=='overview';
 $('ordersSection').hidden=name!=='orders';
 $('menuSection').hidden=name!=='menu';
 $('storeSection').hidden=name!=='store';
}
document.querySelectorAll('[data-section]').forEach(b=>b.onclick=()=>{showSection(b.dataset.section);if(b.dataset.section==='orders')loadOrders();});
$('refreshOrders').onclick=()=>loadOrders();
setInterval(()=>{
 if(user&&store&&!document.hidden)loadOrders(true);
},12000);
db?.auth.onAuthStateChange((_event,session)=>{if(!session&&user){user=null;store=null;showLogin('Your session has ended. Please sign in again.');}});
if(!db)showLogin('The database connection could not be initialised. Reload and try again.',true);else db.auth.getSession().then(({data,error})=>{if(error)showLogin(error.message,true);else if(data.session)loadMerchant(data.session.user).catch(err=>showLogin(err.message,true));});
})();