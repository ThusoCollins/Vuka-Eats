const categories=[['All','ALL'],['Burgers','BURG'],['Pizza','PIZZA'],['Chicken','CHICK'],['Traditional meals','MEALS'],['Kota & local','KOTA'],['Drinks & desserts','DRINKS'],['Bakery','BAKERY']];
const CATEGORY_LABELS={burgers_fast_food:'Burgers',pizza:'Pizza',chicken:'Chicken',traditional_meals:'Traditional meals',kota_local:'Kota & local',drinks_desserts:'Drinks & desserts',bakery:'Bakery',other:'Other'};
let stores=[];
let products=[];
let activeCategory='All';
let cart=[];
const $=s=>document.querySelector(s);
const money=n=>'R'+Number(n||0).toFixed(2);
const db=window.vukaSupabase;
const DELIVERY_ADDRESS_KEY='dashExpressDeliveryAddress';
const CART_KEY='dashExpressCart';
let deliveryAddress=null;
function escapeHTML(value){return String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function normaliseArea(value){return String(value||'').trim().replace(/\s+/g,' ').toLocaleLowerCase('en-ZA');}
function categoryLabel(value){const key=String(value||'').trim().toLowerCase().replace(/[\s&-]+/g,'_');return CATEGORY_LABELS[key]||CATEGORY_LABELS[String(value||'').trim().toLowerCase()]||String(value||'Other').replaceAll('_',' ');}
function formatDeliveryAddress(address){return address.area||'';}
function loadDeliveryAddress(){
  try{const saved=localStorage.getItem(DELIVERY_ADDRESS_KEY);if(!saved)return null;const parsed=JSON.parse(saved);if(!parsed)return null;const area=typeof parsed==='string'?parsed:parsed.area;return area&&String(area).trim()?{area:String(area).trim(),latitude:parsed.latitude??null,longitude:parsed.longitude??null}:null;}catch(error){return null;}
}
function updateDeliveryLocationLabel(){
  const label=$('#locationLabel');
  if(label)label.textContent=deliveryAddress?formatDeliveryAddress(deliveryAddress):'Choose your area';
}
function openDeliveryAddressDialog(){
  $('#deliveryArea').value=deliveryAddress?.area||'';
  $('#deliveryLatitude').value=deliveryAddress?.latitude??'';
  $('#deliveryLongitude').value=deliveryAddress?.longitude??'';
  $('#gpsPinStatus').textContent=deliveryAddress?.latitude!=null?'GPS pin saved. You can update it or continue without it.':'A pin helps identify your location more accurately. You can skip this.';
  $('#addressFormError').hidden=true;
  const dialog=$('#deliveryAddressDialog');
  if(!dialog.open)dialog.showModal();
}
function addCurrentLocationPin(){
  const status=$('#gpsPinStatus');
  if(!navigator.geolocation){status.textContent='GPS location is not available in this browser. You can continue without a pin.';return;}
  status.textContent='Requesting location permission…';
  navigator.geolocation.getCurrentPosition(position=>{
    $('#deliveryLatitude').value=position.coords.latitude;
    $('#deliveryLongitude').value=position.coords.longitude;
    status.textContent='GPS pin added. Continue when ready.';
  },error=>{
    status.textContent=error.code===1?'Location permission was declined. You can continue without a pin.':'Could not get your location. You can continue without a pin.';
  },{enableHighAccuracy:true,timeout:12000,maximumAge:60000});
}
async function saveDeliveryAddress(event){
  event.preventDefault();
  const area=$('#deliveryArea').value.trim();
  if(!area){$('#addressFormError').textContent='Enter your area to continue.';$('#addressFormError').hidden=false;return;}
  const address={area,latitude:$('#deliveryLatitude').value?Number($('#deliveryLatitude').value):null,longitude:$('#deliveryLongitude').value?Number($('#deliveryLongitude').value):null,updatedAt:new Date().toISOString()};
  try{localStorage.setItem(DELIVERY_ADDRESS_KEY,JSON.stringify(address));}
  catch(error){$('#addressFormError').textContent='Could not save your area in this browser. Please try again.';$('#addressFormError').hidden=false;return;}
  deliveryAddress=address;
  updateDeliveryLocationLabel();
  updateCartLocation();
  $('#deliveryAddressDialog').close();
  await loadMarketplaceData();
}
function loadCart(){
  try{
    const saved=JSON.parse(localStorage.getItem(CART_KEY)||'[]');
    if(!Array.isArray(saved))return [];
    return saved.map(item=>{
      const product=products.find(p=>String(p.id)===String(item.id));
      const qty=Math.floor(Number(item.qty));
      return product&&qty>0?{...product,qty}:null;
    }).filter(Boolean);
  }catch(error){return [];}
}
function saveCart(){try{localStorage.setItem(CART_KEY,JSON.stringify(cart.map(({id,qty})=>({id,qty}))));}catch(error){}}
function renderCategories(){
  const categoryList=$('#categoryList');
  if(!categoryList)return;
  categoryList.innerHTML=categories.map(([name,icon])=>`<button class="category-card ${activeCategory===name?'active':''}" data-category="${escapeHTML(name)}"><span class="category-icon">${escapeHTML(icon)}</span><strong>${escapeHTML(name)}</strong></button>`).join('');
  document.querySelectorAll('[data-category]').forEach(b=>b.addEventListener('click',()=>{activeCategory=b.dataset.category;renderCategories();renderAll()}));
}
function renderStores(){
  const grid=$('#storeGrid');
  if(!grid)return;
  const filtered=stores.filter(s=>activeCategory==='All'||s.categoryLabel===activeCategory);
  grid.innerHTML=filtered.length?filtered.map(s=>`<article class="store-card">
    <div class="store-visual" style="background:#F5F5F5">
      <span class="store-badge">${s.is_open?'OPEN':'CLOSED'}</span>
      <span class="store-kind">${escapeHTML(s.categoryLabel)}</span>
      <strong>${escapeHTML(s.initials)}</strong>
    </div>
    <div class="store-info">
      <h3>${escapeHTML(s.name)}</h3>
      <p>${escapeHTML(s.description||s.address||'Food available for delivery in '+(deliveryAddress?.area||'your area'))}</p>
      <div class="store-meta"><span>${s.is_open?'Accepting orders':'Currently closed'}</span></div>
    </div>
  </article>`).join(''):'<p class="muted">No published food businesses are available in this area yet.</p>';
}
function renderProducts(){
  const grid=$('#productGrid');
  if(!grid)return;
  const filtered=products.filter(p=>activeCategory==='All'||p.categoryLabel===activeCategory);
  grid.innerHTML=filtered.length?filtered.map(p=>`<article class="product-card">
    <div class="product-visual">${p.image_url?`<img src="${escapeHTML(p.image_url)}" alt="${escapeHTML(p.name)}" loading="lazy">`:escapeHTML(p.categoryLabel)}</div>
    <div class="product-info">
      <small>${escapeHTML(p.store)}</small>
      <h3>${escapeHTML(p.name)}</h3>
      <div class="product-bottom"><strong>${money(p.price)}</strong><button class="add-button" data-add="${escapeHTML(p.id)}">+ Add</button></div>
    </div>
  </article>`).join(''):'<p class="muted">No available dishes have been listed by food businesses in this area yet.</p>';
  document.querySelectorAll('[data-add]').forEach(b=>b.addEventListener('click',()=>addToCart(b.dataset.add)));
}
function renderAll(){renderStores();renderProducts();}
function showInfo(title,text,eyebrow='DASH EXPRESS'){$('#dialogTitle').textContent=title;$('#dialogText').textContent=text;$('#dialogEyebrow').textContent=eyebrow;$('#infoDialog').showModal();}
function addToCart(id){
  const p=products.find(x=>String(x.id)===String(id));
  if(!p)return;
  if(cart.length&&String(cart[0].store_id)!==String(p.store_id)){
    showInfo('One store per order','Your basket already contains items from another food business. Remove those items before ordering from a different store.','YOUR BASKET');
    return;
  }
  const line=cart.find(x=>String(x.id)===String(id));
  if(line)line.qty++;else cart.push({...p,qty:1});
  saveCart();renderCart();
}
function changeQty(id,delta){
  const line=cart.find(x=>String(x.id)===String(id));
  if(!line)return;
  line.qty+=delta;
  if(line.qty<=0)cart=cart.filter(x=>String(x.id)!==String(id));
  saveCart();renderCart();
}
function renderCart(){
  const count=cart.reduce((n,x)=>n+x.qty,0);
  const total=cart.reduce((n,x)=>n+x.qty*x.price,0);
  $('#cartCount').textContent=count;
  $('#subtotal').textContent=money(total);
  $('#checkoutButton').disabled=count===0;
  $('#openCart').setAttribute('aria-label','Open basket, '+count+' '+(count===1?'item':'items'));
  $('#cartItems').innerHTML=count?cart.map(x=>`<div class="cart-line"><div><strong>${escapeHTML(x.name)}</strong><small>${escapeHTML(x.store)} · ${money(x.price)} each</small></div><div class="qty"><button data-qty="${escapeHTML(x.id)}" data-delta="-1">−</button><strong>${x.qty}</strong><button data-qty="${escapeHTML(x.id)}" data-delta="1">+</button></div></div>`).join(''):'<div class="empty-cart">Your basket is empty.<br/><span>Find your next meal nearby.</span></div>';
  document.querySelectorAll('[data-qty]').forEach(b=>b.addEventListener('click',()=>changeQty(b.dataset.qty,Number(b.dataset.delta))));
}
async function loadMarketplaceData(){
  const storeGrid=$('#storeGrid'),productGrid=$('#productGrid');
  if(!deliveryAddress?.area){
    stores=[];products=[];renderAll();
    if(storeGrid)storeGrid.innerHTML='<p class="muted">Choose your delivery area to see food businesses.</p>';
    if(productGrid)productGrid.innerHTML='<p class="muted">Available dishes will appear after you choose an area.</p>';
    return;
  }
  if(!db){
    if(storeGrid)storeGrid.innerHTML='<p class="muted">The marketplace connection is unavailable. Please refresh and try again.</p>';
    if(productGrid)productGrid.innerHTML='';
    return;
  }
  if(storeGrid)storeGrid.innerHTML='<p class="muted">Loading food businesses…</p>';
  if(productGrid)productGrid.innerHTML='<p class="muted">Loading available dishes…</p>';
  const areaKey=normaliseArea(deliveryAddress.area);
  const {data:storeRows,error:storeError}=await db.from('stores')
    .select('id,merchant_id,name,slug,description,category,address,phone,is_open,is_published,delivery_area,delivery_area_key')
    .eq('is_published',true)
    .eq('delivery_area_key',areaKey)
    .order('name',{ascending:true});
  if(storeError){
    console.error('Dash Express store lookup failed:',storeError);
    if(storeGrid)storeGrid.innerHTML='<p class="muted">Could not load food businesses. The marketplace database migration may still need to be applied.</p>';
    if(productGrid)productGrid.innerHTML='';
    return;
  }
  stores=(storeRows||[]).map(s=>({
    ...s,
    categoryLabel:categoryLabel(s.category),
    initials:String(s.name||'').trim().split(/\s+/).slice(0,2).map(part=>part[0]||'').join('').toUpperCase()
  }));
  const openStoreIds=stores.filter(s=>s.is_open).map(s=>s.id);
  if(openStoreIds.length){
    const {data:productRows,error:productError}=await db.from('products')
      .select('id,store_id,category_id,name,description,price_cents,image_url,is_available,stock_quantity,category:product_categories(name,slug)')
      .in('store_id',openStoreIds)
      .eq('is_available',true)
      .order('name',{ascending:true});
    if(productError){
      console.error('Dash Express product lookup failed:',productError);
      products=[];
      if(productGrid)productGrid.innerHTML='<p class="muted">Food businesses are available, but their menus could not be loaded.</p>';
    }else{
      const storeById=new Map(stores.map(s=>[String(s.id),s]));
      products=(productRows||[])
        .filter(p=>p.stock_quantity===null||p.stock_quantity===undefined||Number(p.stock_quantity)>0)
        .map(p=>{
          const store=storeById.get(String(p.store_id));
          const cat=p.category?.name||p.category?.slug||store?.category||'Other';
          return {...p,store:store?.name||'Food business',price:Number(p.price_cents)/100,categoryLabel:categoryLabel(cat)};
        });
      if(productGrid&&!products.length)productGrid.innerHTML='<p class="muted">No available dishes have been listed by food businesses in this area yet.</p>';
    }
  }else{
    products=[];
    if(productGrid)productGrid.innerHTML='<p class="muted">No food businesses are currently accepting orders in this area.</p>';
  }
  cart=loadCart();
  saveCart();
  renderAll();
  renderCart();
}
function updateCartLocation(){const label=$('#cartLocation');if(label)label.textContent=deliveryAddress?'Delivery area: '+formatDeliveryAddress(deliveryAddress):'Delivery area not selected';}
function openCart(){$('#overlay').hidden=false;$('#cartDrawer').classList.add('open');$('#cartDrawer').setAttribute('aria-hidden','false');document.body.classList.add('cart-open');updateCartLocation();$('#closeCart').focus();}
function closeCart(){$('#overlay').hidden=true;$('#cartDrawer').classList.remove('open');$('#cartDrawer').setAttribute('aria-hidden','true');document.body.classList.remove('cart-open');$('#openCart').focus();}
document.addEventListener('keydown',event=>{if(event.key==='Escape'&&$('#cartDrawer').classList.contains('open'))closeCart();});
$('#deliveryArea').addEventListener('input',()=>{if($('#deliveryLatitude').value||$('#deliveryLongitude').value){$('#deliveryLatitude').value='';$('#deliveryLongitude').value='';$('#gpsPinStatus').textContent='Area changed. Add a new GPS pin if you want to update the location too.';}});
$('#deliveryAddressDialog').addEventListener('cancel',event=>event.preventDefault());
$('#deliveryAddressForm').addEventListener('submit',saveDeliveryAddress);
$('#useCurrentLocation').addEventListener('click',addCurrentLocationPin);
deliveryAddress=loadDeliveryAddress();
updateDeliveryLocationLabel();
updateCartLocation();
$('#year').textContent=new Date().getFullYear();
$('#openCart').addEventListener('click',openCart);
$('#closeCart').addEventListener('click',closeCart);
$('#overlay').addEventListener('click',closeCart);
$('#changeLocation').addEventListener('click',openDeliveryAddressDialog);
$('#checkoutButton').addEventListener('click',()=>showInfo('Checkout is not connected yet',deliveryAddress?'Selected area: '+formatDeliveryAddress(deliveryAddress)+'. Checkout and order submission are the next development phase.':'Please enter a delivery address before checkout.','CHECKOUT'));
renderCategories();
renderAll();
renderCart();
if(!deliveryAddress)openDeliveryAddressDialog();
else loadMarketplaceData();
