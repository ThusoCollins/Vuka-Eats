const categories=[['All','ALL'],['Burgers','BURG'],['Pizza','PIZZA'],['Chicken','CHICK'],['Traditional meals','MEALS'],['Kota & local','KOTA'],['Drinks & desserts','DRINKS'],['Bakery','BAKERY']];
const CATEGORY_LABELS={burgers_fast_food:'Burgers',pizza:'Pizza',chicken:'Chicken',traditional_meals:'Traditional meals',kota_local:'Kota & local',drinks_desserts:'Drinks & desserts',bakery:'Bakery',other:'Other'};
let stores=[];
let products=[];
let dailyBestSellerUnits=new Map();
let storeAreaAvailability=new Map();
let selectedStoreSlug=new URLSearchParams(window.location.search).get('store');
let activeCategory='All';
let checkoutFeeReady=false,checkoutBankReady=false;
let cart=[];
const $=s=>document.querySelector(s);
const money=n=>'R'+Number(n||0).toFixed(2);
const db=window.vukaSupabase;
const DISTANCE_CHECKOUT_ENABLED=window.DASH_EXPRESS_SUPABASE_CONFIG?.distanceCheckoutEnabled===true;
const DELIVERY_ADDRESS_KEY='dashExpressDeliveryAddress';
const CART_KEY='dashExpressCart';
const GUEST_CHECKOUT_TOKEN_KEY='dashExpressGuestCheckoutToken';
let deliveryAddress=null;
let checkoutCoordinates={latitude:null,longitude:null};
let checkoutMap=null,checkoutMarker=null;
let checkoutPinConfirmed=false,checkoutQuote=null,checkoutQuoteRequestVersion=0,guestCheckoutToken=null;
let addressSuggestionTimer=null,addressSuggestionController=null,addressSuggestionRequest=0;
function escapeHTML(value){return String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function normaliseArea(value){return String(value||'').trim().replace(/\s+/g,' ').toLocaleLowerCase('en-ZA');}
function categoryLabel(value){const key=String(value||'').trim().toLowerCase().replace(/[\s&-]+/g,'_');return CATEGORY_LABELS[key]||CATEGORY_LABELS[String(value||'').trim().toLowerCase()]||String(value||'Other').replaceAll('_',' ');}
function formatDeliveryAddress(address){return address.area||'';}
function storeServesCustomerArea(store){return !!(deliveryAddress?.area&&storeAreaAvailability.get(String(store.id))===true);}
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
 if(new URLSearchParams(window.location.search).get('checkout')==='account')openCheckout('account');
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
// Artwork and photo selection use only the storefront data already in memory.
const discoveryArt={
  'Bakery':'M5 21h30M8 19v-7h24v7M10 12c3 3 6 3 10 0 4 3 7 3 10 0M20 12V7m0-4c-4 3-3 5 0 5s4-2 0-5Z',
  'Burgers':'M6 12a14 9 0 0 1 28 0ZM6 16h28M6 20h28c0 4-2 6-6 6H12c-4 0-6-2-6-6ZM16 8h1m6-1h1',
  'Pizza':'M8 5c7-3 17-3 24 0L21 27ZM10 9c6-2 13-2 19 0M17 13h1m5 2h1m-4 5h1',
  'Chicken':'M16 18c-4-4-2-10 2-13 5-4 11-2 13 2s0 9-5 11c-2 1-4 1-6 0l-5 6a3 3 0 1 1-4-4 3 3 0 1 1 4-3ZM31 22l3 4m1-7 3 2',
  'Traditional meals':'M5 13h30c0 9-6 13-15 13S5 22 5 13ZM14 9c3-2-2-4 0-6m6 6c3-2-2-4 0-6m6 6c3-2-2-4 0-6',
  'Kota & local':'M7 13 20 4l13 9M7 13h26v8l-4 4H11l-4-4ZM11 17h18m-18 4h18',
  'Drinks & desserts':'M9 9h15l-2 17H11Zm8 0 4-6h5M27 22l3 4 4-7h-7Zm0-3c-2-4 7-4 7 0'
};
function discoveryIllustration(category){
  const path=Object.hasOwn(discoveryArt,category)?discoveryArt[category]:'M4 23h32M8 20a12 12 0 0 1 24 0ZM20 8V5m-2 0h4';
  return `<svg viewBox="0 0 40 30" aria-hidden="true"><path d="${path}"/></svg>`;
}
function discoveryPhoto(category){
  const key=String(category||'').toLowerCase();
  if(key.includes('bakery')||key.includes('cake')||key.includes('dessert'))return './dispatch-cake.webp';
  if(key.includes('chicken'))return 'https://images.unsplash.com/photo-1626082927389-6cd097cdc6ec?auto=format&fit=crop&w=1000&q=85';
  if(key.includes('burger'))return 'https://images.unsplash.com/photo-1568901346375-23c9450c58cd?auto=format&fit=crop&w=1000&q=85';
  if(key.includes('pizza'))return 'https://images.unsplash.com/photo-1513104890138-7c749659a591?auto=format&fit=crop&w=1000&q=85';
  if(key.includes('traditional')||key.includes('meal'))return 'https://images.unsplash.com/photo-1547592180-85f173990554?auto=format&fit=crop&w=1000&q=85';
  if(key.includes('kota')||key.includes('local'))return 'https://images.unsplash.com/photo-1626082927389-6cd097cdc6ec?auto=format&fit=crop&w=1000&q=85';
  return 'https://images.unsplash.com/photo-1547592180-85f173990554?auto=format&fit=crop&w=1000&q=85';
}
function revealDiscoveryPhotos(grid){
  grid.querySelectorAll('.discovery-photo').forEach(photo=>{
    const reveal=()=>{if(photo.naturalWidth)photo.classList.add('is-ready');};
    photo.addEventListener('load',reveal);
    photo.addEventListener('error',()=>{
      const fallback=photo.dataset.fallback;
      if(fallback&&photo.getAttribute('src')!==fallback){photo.setAttribute('src',fallback);return;}
      photo.classList.remove('is-ready');
    });
    if(photo.complete){
      if(photo.naturalWidth)reveal();
      else photo.dispatchEvent(new Event('error'));
    }
  });
}
function emptyStateMarkup(title,message,action,label,kind='link'){
  const control=kind==='button'
    ?'<button class="empty-state-action" type="button" data-empty-location>'+escapeHTML(label)+'</button>'
    :'<a class="empty-state-action" href="'+escapeHTML(action)+'">'+escapeHTML(label)+'</a>';
  return '<div class="empty-state-card">'+
    '<svg viewBox="0 0 64 52" aria-hidden="true"><path d="M8 18 32 5l24 13v27H8zM8 18h48M20 18v27m24-27v27M25 30h14" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/><path d="M27 38h10" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"/></svg>'+
    '<h3>'+escapeHTML(title)+'</h3><p>'+escapeHTML(message)+'</p>'+control+'</div>';
}
function renderStores(){
  const grid=$('#storeGrid');
  if(!grid)return;
  const filtered=stores.filter(s=>activeCategory==='All'||s.categoryLabel===activeCategory);
  const photos=new Map();
  products.forEach(product=>{
    if(!product.image_url?.trim())return;
    const key=String(product.store_id);
    const photo=photos.get(key);
    if(!photo||(photo.categoryLabel==='Drinks & desserts'&&product.categoryLabel!=='Drinks & desserts'))photos.set(key,product);
  });
  grid.innerHTML=filtered.length?filtered.map(s=>{
    const photo=photos.get(String(s.id));
    const cakes=/^ae cakes$/i.test(s.name.trim().replace(/\s+/g,' '));
    const category=cakes?'Cakes & baking':(s.categoryLabel==='Other'?'Local kitchen':s.categoryLabel);
    const fallback=discoveryPhoto(category);
    const source=photo&&photo.image_url?photo.image_url:fallback;
    const area=String(s.delivery_area||'').trim();
    const servesCustomerArea=storeServesCustomerArea(s);
    const areaLabel=deliveryAddress?.area?(servesCustomerArea?'Delivers to your area':'Outside your delivery area'):'Set delivery area to check';
    return '<a class="store-card" href="?store='+encodeURIComponent(s.slug)+'" aria-label="View '+escapeHTML(s.name)+' menu">'+
      '<div class="store-visual">'+
        '<div class="store-art" aria-hidden="true">'+discoveryIllustration(cakes?'Bakery':s.categoryLabel)+'<span>'+escapeHTML(s.initials)+'</span></div>'+
        '<img class="discovery-photo" src="'+escapeHTML(source)+'" data-fallback="'+escapeHTML(fallback)+'" alt="'+escapeHTML(photo?.name||('Food from '+s.name))+'" loading="lazy" decoding="async">'+
        '<span class="store-badge '+(s.is_open?'is-open':'is-closed')+'">'+(s.is_open?'Taking orders':'Closed')+'</span>'+
        '<span class="store-area-badge '+(servesCustomerArea?'serves-area':'outside-area')+'">'+escapeHTML(areaLabel)+'</span>'+
        '<div class="store-photo-caption"><span class="store-photo-name">'+escapeHTML(s.name)+'</span><span class="store-photo-tagline">'+escapeHTML(area)+'</span></div>'+
      '</div>'+
    '</a>';
  }).join(''):emptyStateMarkup('No kitchens in this area yet','Try another delivery area to see which food businesses are available.','','Choose another area','button');
  revealDiscoveryPhotos(grid);
}
function productCardMarkup(p){
  const fallback=discoveryPhoto(p.categoryLabel);
  const source=p.image_url?.trim()||fallback;
  return '<article class="product-card">'+
    '<div class="product-visual"><span class="product-fallback" aria-hidden="true">'+discoveryIllustration(p.categoryLabel)+escapeHTML(p.categoryLabel)+'</span>'+
    '<img class="discovery-photo" src="'+escapeHTML(source)+'" data-fallback="'+escapeHTML(fallback)+'" alt="'+escapeHTML(p.name)+'" loading="lazy" decoding="async"></div>'+
    '<div class="product-info"><small>'+escapeHTML(p.store)+'</small><h3>'+escapeHTML(p.name)+'</h3>'+
    '<div class="product-bottom"><strong>'+money(p.price)+'</strong><button class="add-button" data-add="'+escapeHTML(p.id)+'" '+(p.storeIsOpen?'':'disabled title="This restaurant is currently closed"')+'>'+(p.storeIsOpen?'+ Add':'Closed')+'</button></div></div>'+
  '</article>';
}
function bindAddButtons(container){
  if(!container)return;
  container.querySelectorAll('[data-add]').forEach(b=>b.addEventListener('click',()=>{
    if(!addToCart(b.dataset.add))return;
    const original=b.textContent;
    b.textContent='Added';
    b.setAttribute('aria-label','Added to basket');
    b.classList.add('is-added');
    window.setTimeout(()=>{b.textContent=original;b.removeAttribute('aria-label');b.classList.remove('is-added');},1300);
  }));
}
function renderProducts(){
  const grid=$('#productGrid');
  if(!grid)return;
  const filtered=products.filter(p=>p.storeIsOpen&&(activeCategory==='All'||p.categoryLabel===activeCategory)&&dailyBestSellerUnits.has(String(p.id)))
    .sort((a,b)=>(dailyBestSellerUnits.get(String(b.id))||0)-(dailyBestSellerUnits.get(String(a.id))||0));
  grid.innerHTML=filtered.length?filtered.slice(0,8).map(productCardMarkup).join(''):
    emptyStateMarkup('Today’s best-sellers will appear here','As customers place orders today, the most popular dishes will appear in this section.','#storeGrid','Browse restaurants');
  revealDiscoveryPhotos(grid);
  bindAddButtons(grid);
}
function renderSelectedStoreMenu(){
  const section=$('#restaurantMenuSection');
  if(!section)return;
  const store=stores.find(s=>s.slug===selectedStoreSlug);
  const homeSections=[$('.hero'),$('.store-section'),$('.product-section'),$('.merchant-banner')];
  if(!selectedStoreSlug){section.hidden=true;homeSections.forEach(node=>{if(node)node.hidden=false;});return;}
  homeSections.forEach(node=>{if(node)node.hidden=true;});
  section.hidden=false;
  if(!store){
    $('#restaurantMenuName').textContent='Restaurant not found';
    $('#restaurantMenuArea').textContent='';
    $('#restaurantMenuStatus').textContent='';
    $('#restaurantMenuGrid').innerHTML='<p class="muted">This restaurant could not be found. Return to the homepage and choose another restaurant.</p>';
    return;
  }
  $('#restaurantMenuName').textContent=store.name;
  $('#restaurantMenuArea').textContent=store.delivery_area||'Delivery area not specified';
  const servesCustomerArea=storeServesCustomerArea(store);
  const areaStatus=deliveryAddress?.area?(servesCustomerArea?'Delivers to your area':'Outside your delivery area'):'Set delivery area to check';
  $('#restaurantMenuStatus').textContent=(store.is_open?'Taking orders':'Currently closed')+' · '+areaStatus;
  const menu=products.filter(p=>String(p.store_id)===String(store.id));
  const grid=$('#restaurantMenuGrid');
  grid.innerHTML=menu.length?menu.map(productCardMarkup).join(''):
    '<p class="muted">This restaurant has no available menu items right now.</p>';
  revealDiscoveryPhotos(grid);
  bindAddButtons(grid);
}
function bindEmptyStateActions(){
  document.querySelectorAll('[data-empty-location]').forEach(button=>button.addEventListener('click',openDeliveryAddressDialog));
}
function renderAll(){renderStores();renderProducts();renderSelectedStoreMenu();bindEmptyStateActions();}
function showInfo(title,text,eyebrow='DASH EXPRESS'){$('#dialogTitle').textContent=title;$('#dialogText').textContent=text;$('#dialogEyebrow').textContent=eyebrow;const track=$('#trackOrderLink');if(track)track.hidden=true;$('#infoDialog').showModal();}
function addToCart(id){
  const p=products.find(x=>String(x.id)===String(id));
  if(!p)return false;
  if(p.storeIsOpen===false){showInfo('Restaurant closed','This restaurant is not currently taking orders. You can browse its menu and order when it reopens.','RESTAURANT STATUS');return false;}
  if(cart.length&&String(cart[0].store_id)!==String(p.store_id)){
    showInfo('One store per order','Your basket already contains items from another food business. Remove those items before ordering from a different store.','YOUR BASKET');
    return false;
  }
  const line=cart.find(x=>String(x.id)===String(id));
  if(line)line.qty++;else cart.push({...p,qty:1});
  saveCart();renderCart();
  return true;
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
  const floatingCount=$('#floatingCartCount');
  const floatingButton=$('#floatingBasketButton');
  if(floatingCount)floatingCount.textContent=count;
  if(floatingButton)floatingButton.setAttribute('aria-label','Open basket, '+count+' '+(count===1?'item':'items'));
  $('#subtotal').textContent=money(total);
  $('#checkoutButton').disabled=count===0;
  $('#openCart').setAttribute('aria-label','Open basket, '+count+' '+(count===1?'item':'items'));
  $('#cartItems').innerHTML=count?cart.map(x=>`<div class="cart-line"><div><strong>${escapeHTML(x.name)}</strong><small>${escapeHTML(x.store)} · ${money(x.price)} each</small></div><div class="qty"><button data-qty="${escapeHTML(x.id)}" data-delta="-1">−</button><strong>${x.qty}</strong><button data-qty="${escapeHTML(x.id)}" data-delta="1">+</button></div></div>`).join(''):'<div class="empty-cart"><svg viewBox="0 0 64 52" aria-hidden="true"><path d="M8 9h7l5 26h25l7-19H18M25 44h.1M43 44h.1" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/><path d="M27 20h12m-6-6v12" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg><strong>Your basket is empty</strong><span>Find a meal you would like to order.</span><a class="empty-state-action" id="emptyBasketBrowse" href="#storeGrid">Browse restaurants</a></div>';
  const browse=$('#emptyBasketBrowse');
  if(browse)browse.addEventListener('click',closeCart);
  document.querySelectorAll('[data-qty]').forEach(b=>b.addEventListener('click',()=>changeQty(b.dataset.qty,Number(b.dataset.delta))));
}
async function loadMarketplaceData(){
  const storeGrid=$('#storeGrid'),productGrid=$('#productGrid');
  if(!db){
    if(storeGrid)storeGrid.innerHTML='<p class="muted">The marketplace connection is unavailable. Please refresh and try again.</p>';
    if(productGrid)productGrid.innerHTML='';
    return;
  }
  if(storeGrid)storeGrid.innerHTML='<p class="muted">Loading food businesses…</p>';
  if(productGrid)productGrid.innerHTML='<p class="muted">Loading available dishes…</p>';
  const {data:storeRows,error:storeError}=await db.from('stores')
    .select('id,merchant_id,name,slug,description,category,address,phone,is_open,is_published,delivery_area,delivery_area_key')
    .eq('is_published',true)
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
  storeAreaAvailability=new Map();
  if(deliveryAddress?.area&&stores.length){
    const {data:areaRows,error:areaError}=await db.rpc('get_store_service_area_availability',{p_area:deliveryAddress.area});
    if(areaError){
      console.error('Dash Express delivery-area availability lookup failed:',areaError);
    }else{
      storeAreaAvailability=new Map((areaRows||[]).map(row=>[String(row.store_id),row.is_available===true]));
    }
  }
  const storeIds=stores.map(s=>s.id);
  dailyBestSellerUnits=new Map();
  if(storeIds.length){
    const {data:productRows,error:productError}=await db.from('products')
      .select('id,store_id,category_id,name,description,price_cents,image_url,is_available,stock_quantity,category:product_categories(name,slug)')
      .in('store_id',storeIds)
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
          return {...p,store:store?.name||'Food business',storeIsOpen:!!store?.is_open,price:Number(p.price_cents)/100,categoryLabel:categoryLabel(cat)};
        });
      if(productGrid&&!products.length)productGrid.innerHTML=emptyStateMarkup('No dishes available just yet','Browse the published food businesses to see what is on their menus.','#storeGrid','Browse restaurants');
    }
  }else{
    products=[];
    if(productGrid)productGrid.innerHTML=emptyStateMarkup('No dishes available right now','There are no published menu items available at the moment.','#storeGrid','Browse restaurants');
  }
  const {data:bestSellerRows,error:bestSellerError}=await db.rpc('get_daily_best_sellers',{p_delivery_area_key:null,p_limit:8});
  if(bestSellerError){console.error('Dash Express daily best-seller lookup failed:',bestSellerError);}
  else dailyBestSellerUnits=new Map((bestSellerRows||[]).map(row=>[String(row.product_id),Number(row.units_sold)||0]));
  cart=loadCart();
  saveCart();
  renderAll();
  renderCart();
}

function checkoutMessage(text,error=false){const node=$('#checkoutMessage');node.textContent=text;node.hidden=false;node.classList.toggle('error',error);node.setAttribute('role',error?'alert':'status');}
function buildCheckoutDestination(form=$('#checkoutForm')){
 const fd=new FormData(form);
 const gateNumber=String(fd.get('gateNumber')||'').trim();
 const instructions=String(fd.get('deliveryInstructions')||'').trim();
 const deliveryInstructions=[gateNumber?'Gate/Unit: '+gateNumber:null,instructions||null].filter(Boolean).join(' | ')||null;
 return {
  recipientName:String(fd.get('customerName')||'').trim(),
  phone:String(fd.get('customerPhone')||'').trim(),
  email:String(fd.get('customerEmail')||'').trim()||null,
  addressLine:String(fd.get('addressLine')||'').trim(),
  deliveryArea:String(fd.get('deliveryArea')||'').trim(),
  latitude:checkoutCoordinates.latitude,
  longitude:checkoutCoordinates.longitude,
  deliveryInstructions
 };
}
async function invokeDeliveryCheckout(body){
 const {data,error}=await db.functions.invoke('delivery-checkout',{body});
 if(error){
  let message=error.message||'The delivery checkout service is unavailable.';
  const response=error.context;
  if(response&&typeof response.json==='function'){
   try{const payload=await response.json();if(payload?.error)message=payload.error;}catch(e){}
  }
  throw new Error(message);
 }
 return data;
}
async function loadLegacyCheckoutDeliveryFee(subtotal){
 const button=$('#placeOrderButton');
 try{
  const area=String($('#checkoutArea').value||deliveryAddress?.area||'').trim();
  const selectedStore=stores.find(store=>String(store.id)===String(cart[0]?.store_id));
  let servesArea=false;
  if(selectedStore&&area){
   const {data:availability,error:availabilityError}=await db.rpc('store_can_deliver_to_area',{
    p_store_id:selectedStore.id,
    p_area:area
   });
   if(availabilityError)throw availabilityError;
   servesArea=availability===true;
  }
  if(!servesArea){
   $('#checkoutServiceFee').textContent='Unavailable';
   $('#checkoutDeliveryFee').textContent='Unavailable';
   $('#checkoutTotal').textContent='Unavailable';
   checkoutFeeReady=false;button.disabled=true;
   checkoutMessage('Delivery unavailable. '+(selectedStore?selectedStore.name+' does not deliver to '+(area||'the selected area')+'.':'The restaurant delivery area could not be verified.')+' Change your delivery area or choose another restaurant.',true);
   return;
  }
  const {data,error}=await db.rpc('get_checkout_fee_quote',{
   p_area:area,
   p_subtotal_cents:Math.round(subtotal*100)
  });
  if(error)throw error;
  if(!data||!Number.isInteger(Number(data.delivery_fee_cents))||!Number.isInteger(Number(data.service_fee_cents)))throw new Error('The order fees could not be calculated. Please try again.');
  $('#checkoutServiceFee').textContent=money(Number(data.service_fee_cents)/100);
  $('#checkoutDeliveryFee').textContent=money(Number(data.delivery_fee_cents)/100);
  $('#checkoutTotal').textContent=money(Number(data.total_cents)/100);
  checkoutFeeReady=true;button.disabled=!(checkoutFeeReady&&checkoutBankReady);
 }catch(error){
  $('#checkoutServiceFee').textContent='Unavailable';
  $('#checkoutDeliveryFee').textContent='Unavailable';
  $('#checkoutTotal').textContent='Unavailable';
  checkoutFeeReady=false;button.disabled=true;
  checkoutMessage(error.message||'Could not calculate the order fees.',true);
 }
}
async function loadCheckoutDeliveryFee(subtotal=cart.reduce((sum,item)=>sum+item.qty*item.price,0)){
 if(!DISTANCE_CHECKOUT_ENABLED)return loadLegacyCheckoutDeliveryFee(subtotal);
 const button=$('#placeOrderButton');
 const confirmButton=$('#checkoutConfirmPin');
 const requestVersion=++checkoutQuoteRequestVersion;
 const hasPin=Number.isFinite(checkoutCoordinates.latitude)&&Number.isFinite(checkoutCoordinates.longitude);
 if(!checkoutPinConfirmed||!hasPin){
  checkoutQuote=null;checkoutFeeReady=false;button.disabled=true;
  $('#checkoutServiceFee').textContent='Awaiting pin';
  $('#checkoutDeliveryFee').textContent='Awaiting pin';
  $('#checkoutTotal').textContent='Awaiting pin';
  $('#checkoutRouteDistance').textContent='Confirm the delivery pin to calculate the road distance and delivery fee.';
  return;
 }
 const selectedStore=stores.find(store=>String(store.id)===String(cart[0]?.store_id));
 if(!selectedStore){
  checkoutQuote=null;checkoutFeeReady=false;button.disabled=true;
  checkoutMessage('The restaurant for this basket could not be verified. Reopen your basket and try again.',true);
  return;
 }
 const destination=buildCheckoutDestination();
 if(destination.addressLine.length<5||destination.addressLine.length>300){
  checkoutQuote=null;checkoutFeeReady=false;button.disabled=true;
  $('#checkoutServiceFee').textContent='Awaiting delivery location';
  $('#checkoutDeliveryFee').textContent='Awaiting delivery location';
  $('#checkoutTotal').textContent='Awaiting delivery location';
  $('#checkoutRouteDistance').textContent='Enter a delivery location before calculating the road distance.';
  confirmButton.disabled=false;confirmButton.textContent='Calculate delivery fee';
  checkoutMessage('Enter at least 5 characters for the delivery location. If you do not have a street address, use a nearby landmark and village, for example “Near the clinic, Tshino”.',true);
  return;
 }
 if(!destination.deliveryArea){
  checkoutQuote=null;checkoutFeeReady=false;button.disabled=true;
  confirmButton.disabled=false;confirmButton.textContent='Calculate delivery fee';
  checkoutMessage('Enter your delivery area before calculating the delivery fee.',true);
  return;
 }
 const items=cart.map(item=>({
  productId:String(item.id),
  quantity:item.qty,
  selectedOptions:Array.isArray(item.selectedOptions)?item.selectedOptions:[]
 }));
 button.disabled=true;checkoutFeeReady=false;
 confirmButton.disabled=true;confirmButton.textContent='Calculating road distance…';
 $('#checkoutServiceFee').textContent='Awaiting pin…';
 $('#checkoutDeliveryFee').textContent='Calculating road distance…';
 $('#checkoutTotal').textContent='Awaiting pin…';
 $('#checkoutRouteDistance').textContent='Calculating the driving route and delivery fee…';
 try{
  const result=await invokeDeliveryCheckout({
   action:'quote',
   storeId:selectedStore.id,
   addressId:null,
   destination,
   destinationConfirmation:{confirmed:true},
   items,
   guestCheckoutToken:currentCheckoutMode()==='account'?null:guestCheckoutToken
  });
  if(requestVersion!==checkoutQuoteRequestVersion)return;
  if(!result?.quoteId
      || !Number.isSafeInteger(Number(result.subtotalCents))
      || !Number.isSafeInteger(Number(result.deliveryFeeCents))
      || !Number.isSafeInteger(Number(result.serviceFeeCents))
      || !Number.isSafeInteger(Number(result.totalCents))
      || !Number.isSafeInteger(Number(result.routeDistanceMeters))
      || !Number.isSafeInteger(Number(result.routeDurationSeconds))
      || !Number.isFinite(Date.parse(result.expiresAt))
      || Date.parse(result.expiresAt)<=Date.now()){
   throw new Error('The server returned an incomplete delivery quote. Please try again.');
  }
  checkoutQuote=result;
  if(result.guestCheckoutToken){
   guestCheckoutToken=result.guestCheckoutToken;
   try{sessionStorage.setItem(GUEST_CHECKOUT_TOKEN_KEY,guestCheckoutToken);}catch(e){}
  }
  $('#checkoutSubtotal').textContent=money(Number(result.subtotalCents)/100);
  $('#checkoutServiceFee').textContent=money(Number(result.serviceFeeCents)/100);
  $('#checkoutDeliveryFee').textContent=money(Number(result.deliveryFeeCents)/100);
  $('#checkoutTotal').textContent=money(Number(result.totalCents)/100);
  const distanceKm=(Number(result.routeDistanceMeters)/1000).toFixed(1);
  const routeMinutes=Math.max(1,Math.round(Number(result.routeDurationSeconds)/60));
  $('#checkoutRouteDistance').textContent='Driving distance: '+distanceKm+' km · about '+routeMinutes+' min';
  checkoutFeeReady=true;
  confirmButton.disabled=false;confirmButton.textContent='Update delivery fee';
  button.disabled=!(checkoutFeeReady&&checkoutBankReady);
  checkoutMessage('Delivery fee calculated from the driving route. Review the total before placing your order.');
 }catch(error){
  if(requestVersion!==checkoutQuoteRequestVersion)return;
  checkoutQuote=null;checkoutFeeReady=false;button.disabled=true;
  $('#checkoutServiceFee').textContent='Unavailable';
  $('#checkoutDeliveryFee').textContent='Unavailable';
  $('#checkoutTotal').textContent='Unavailable';
  $('#checkoutRouteDistance').textContent=error.message||'Could not calculate the driving route.';
  confirmButton.disabled=false;confirmButton.textContent='Retry distance quote';
  checkoutMessage(error.message||'Could not calculate the distance delivery fee.',true);
 }
}
async function loadEftBankDetails(){
 const panel=$('#eftBankDetails'),button=$('#placeOrderButton');
 checkoutBankReady=false;button.disabled=true;
 panel.innerHTML='<p>Loading Dash Express bank details...</p>';
 try{
  const {data,error}=await db.rpc('get_public_eft_bank_details');
  if(error)throw error;
  if(!data)throw new Error('EFT bank details are not configured yet. Please try again later.');
  panel.innerHTML='<h3>Payment method: EFT bank transfer</h3>'+
   '<dl class="eft-checkout-details">'+
   '<div><dt>Account holder</dt><dd>'+escapeHtml(data.account_holder)+'</dd></div>'+
   '<div><dt>Bank</dt><dd>'+escapeHtml(data.bank_name)+'</dd></div>'+
   '<div><dt>Account number</dt><dd>'+escapeHtml(data.account_number)+'</dd></div>'+
   '<div><dt>Account type</dt><dd>'+escapeHtml(data.account_type)+'</dd></div>'+
   '<div><dt>Branch code</dt><dd>'+escapeHtml(data.branch_code)+'</dd></div></dl>'+
   '<p>'+escapeHtml(data.payment_instructions)+'</p>'+
   '<p class="eft-checkout-warning">Your order will only be sent to the food business after Dash Express verifies that the EFT payment has cleared.</p>';
  checkoutBankReady=true;button.disabled=!(checkoutFeeReady&&checkoutBankReady);
 }catch(error){
  panel.innerHTML='<p class="checkout-message error">'+escapeHtml(error.message||'EFT bank details could not be loaded.')+'</p>';
  checkoutBankReady=false;button.disabled=true;
 }
}
function escapeHtml(value){return String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function currentCheckoutMode(){return document.querySelector('input[name="checkoutMode"]:checked')?.value||'guest';}
function updateCheckoutMode(){
 if(currentCheckoutMode()==='account'){
  window.location.href='customer-account.html?return=checkout';
 }
 $('#placeOrderButton').textContent='Place order';
}
function invalidateCheckoutQuote(clearPinConfirmation=true){
 checkoutQuoteRequestVersion+=1;
 checkoutQuote=null;
 checkoutFeeReady=false;
 if(clearPinConfirmation)checkoutPinConfirmed=false;
 const placeButton=$('#placeOrderButton');
 if(placeButton)placeButton.disabled=DISTANCE_CHECKOUT_ENABLED||!(checkoutFeeReady&&checkoutBankReady);
 const confirmButton=$('#checkoutConfirmPin');
 if(confirmButton){
  confirmButton.disabled=checkoutCoordinates.latitude==null||checkoutCoordinates.longitude==null;
  confirmButton.textContent='Confirm delivery pin';
 }
 const routeLabel=$('#checkoutRouteDistance');
 if(routeLabel)routeLabel.textContent='Confirm the pin to calculate the road distance and delivery fee.';
 if($('#checkoutServiceFee'))$('#checkoutServiceFee').textContent='Awaiting pin';
 if($('#checkoutDeliveryFee'))$('#checkoutDeliveryFee').textContent='Awaiting pin';
 if($('#checkoutTotal'))$('#checkoutTotal').textContent='Awaiting pin';
}
function setCheckoutMapCoordinates(lat,lng,pan=true){
 checkoutCoordinates={latitude:Number(lat),longitude:Number(lng)};
 if(DISTANCE_CHECKOUT_ENABLED)invalidateCheckoutQuote(true);
 $('#checkoutMapStatus').textContent='Delivery point selected. Approximate location is fine — drag the pin or tap the map to adjust it.';
 if(window.L){
  const point=[Number(lat),Number(lng)];
  if(!checkoutMap){
   checkoutMap=L.map('checkoutDeliveryMap').setView(point,16);
   L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',{maxZoom:19,attribution:'© OpenStreetMap contributors'}).addTo(checkoutMap);
   checkoutMap.on('click',e=>setCheckoutMapCoordinates(e.latlng.lat,e.latlng.lng));
  }
  if(!checkoutMarker)checkoutMarker=L.marker(point,{draggable:true}).addTo(checkoutMap);
  else checkoutMarker.setLatLng(point);
  checkoutMarker.off('dragend').on('dragend',()=>{const p=checkoutMarker.getLatLng();setCheckoutMapCoordinates(p.lat,p.lng,false);});
  if(pan)checkoutMap.setView(point,16);
 }
}
function initCheckoutMap(){
 if(!window.L)return;
 const has=checkoutCoordinates.latitude!=null&&checkoutCoordinates.longitude!=null;
 if(!checkoutMap){
  const areaFallback=deliveryAddress?.latitude!=null&&deliveryAddress?.longitude!=null?[deliveryAddress.latitude,deliveryAddress.longitude]:[-29,24];
  checkoutMap=L.map('checkoutDeliveryMap').setView(has?[checkoutCoordinates.latitude,checkoutCoordinates.longitude]:areaFallback,has?16:(deliveryAddress?.latitude!=null?13:5));
  L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',{maxZoom:19,attribution:'© OpenStreetMap contributors'}).addTo(checkoutMap);
  checkoutMap.on('click',e=>setCheckoutMapCoordinates(e.latlng.lat,e.latlng.lng));
 }
 if(has)setCheckoutMapCoordinates(checkoutCoordinates.latitude,checkoutCoordinates.longitude,false);
 else if(checkoutMarker){checkoutMap.removeLayer(checkoutMarker);checkoutMarker=null;}
 setTimeout(()=>checkoutMap.invalidateSize(),120);
}
function clearCheckoutMapPin(){
 checkoutCoordinates={latitude:null,longitude:null};
 if(DISTANCE_CHECKOUT_ENABLED)invalidateCheckoutQuote(true);
 if(checkoutMap&&checkoutMarker){checkoutMap.removeLayer(checkoutMarker);checkoutMarker=null;}
}
function useCheckoutGps(){
 const status=$('#checkoutMapStatus');
 if(!navigator.geolocation){status.textContent='GPS is not available in this browser.';return;}
 status.textContent='Requesting location permission…';
 navigator.geolocation.getCurrentPosition(p=>setCheckoutMapCoordinates(p.coords.latitude,p.coords.longitude),e=>{
  status.textContent=e.code===1?'Location permission was declined.':'Could not obtain GPS location.';
 },{enableHighAccuracy:true,timeout:15000,maximumAge:60000});
}
function checkoutPlaceLabel(properties){
 const street=[properties.housenumber,properties.street].filter(Boolean).join(' ').trim();
 const primary=properties.name||street||properties.locality||properties.city||properties.district||properties.county||'Map location';
 const secondary=[street&&street!==primary?street:null,properties.locality,properties.city,properties.district,properties.county,properties.state,properties.postcode,properties.country]
  .filter((value,index,array)=>value&&value!==primary&&array.indexOf(value)===index);
 return {primary:String(primary),secondary:secondary.join(', '),full:[primary,...secondary].join(', ')};
}
function closeCheckoutAddressSuggestions(){
 const list=$('#checkoutAddressSuggestions');
 if(list){list.hidden=true;list.innerHTML='';}
 $('#checkoutAddressLine')?.setAttribute('aria-expanded','false');
}
function renderCheckoutAddressSuggestions(features,query){
 const list=$('#checkoutAddressSuggestions'),input=$('#checkoutAddressLine');
 if(!list||!input)return;
 if(!features.length){
  list.innerHTML='<div class="address-suggestion-empty">No matching map places found. You can still enter directions and set the pin manually.</div>';
  list.hidden=false;input.setAttribute('aria-expanded','true');return;
 }
 list.innerHTML=features.map((feature,index)=>{
  const label=checkoutPlaceLabel(feature.properties||{});
  return '<button type="button" class="address-suggestion" role="option" aria-selected="false" data-address-result="'+index+'">'+
   '<span class="address-suggestion-marker" aria-hidden="true">⌖</span><span class="address-suggestion-copy"><strong>'+escapeHTML(label.primary)+'</strong><small>'+escapeHTML(label.secondary||'South Africa')+'</small></span></button>';
 }).join('');
 list.hidden=false;input.setAttribute('aria-expanded','true');
 list._features=features;
}
const LIMPOPO_SEARCH_BOUNDS={west:26.4,south:-25.6,east:31.9,north:-22.0};
function isWithinLimpopoSearchBounds(latitude,longitude){
 return Number.isFinite(latitude)&&Number.isFinite(longitude)&&
  longitude>=LIMPOPO_SEARCH_BOUNDS.west&&longitude<=LIMPOPO_SEARCH_BOUNDS.east&&
  latitude>=LIMPOPO_SEARCH_BOUNDS.south&&latitude<=LIMPOPO_SEARCH_BOUNDS.north;
}
function checkoutAddressSearchFocus(area,address){
 const value=String(area||'').toLowerCase();
 const searchText=String(address||'').toLowerCase();
 if(/(^|\D)0950(\D|$)/.test(value+' '+searchText)||value.includes('thohoyandou')||searchText.includes('thohoyandou'))return {latitude:-22.9456,longitude:30.4850};
 if(/(^|\D)0952(\D|$)/.test(value+' '+searchText)||value.includes('vuwani')||value.includes('tshino')||searchText.includes('vuwani')||searchText.includes('tshino'))return {latitude:-23.11768559,longitude:30.40396092};
 if(isWithinLimpopoSearchBounds(checkoutCoordinates.latitude,checkoutCoordinates.longitude)){
  return {latitude:checkoutCoordinates.latitude,longitude:checkoutCoordinates.longitude};
 }
 if(isWithinLimpopoSearchBounds(deliveryAddress?.latitude,deliveryAddress?.longitude)){
  return {latitude:deliveryAddress.latitude,longitude:deliveryAddress.longitude};
 }
 return {latitude:-22.98,longitude:30.45};
}
async function searchCheckoutAddressSuggestions(){
 const input=$('#checkoutAddressLine'),list=$('#checkoutAddressSuggestions');
 if(!input||!list)return;
 const address=input.value.trim(),area=$('#checkoutArea').value.trim();
 if(address.length<3){closeCheckoutAddressSuggestions();return;}
 const requestId=++addressSuggestionRequest;
 if(addressSuggestionController)addressSuggestionController.abort();
 addressSuggestionController=new AbortController();
 const queryParts=[address,area,'Limpopo','South Africa'];
 const query=queryParts.filter((part,index)=>part&&queryParts.findIndex(item=>item.toLowerCase()===part.toLowerCase())===index).join(', ');
 list.innerHTML='<div class="address-suggestion-loading">Searching Limpopo map locations…</div>';
 list.hidden=false;input.setAttribute('aria-expanded','true');
 try{
  const params=new URLSearchParams({q:query,limit:'10',lang:'en'});
  params.set('bbox',[LIMPOPO_SEARCH_BOUNDS.west,LIMPOPO_SEARCH_BOUNDS.south,LIMPOPO_SEARCH_BOUNDS.east,LIMPOPO_SEARCH_BOUNDS.north].join(','));
  const focus=checkoutAddressSearchFocus(area,address);
  params.set('lat',String(focus.latitude));params.set('lon',String(focus.longitude));
  const response=await fetch('https://photon.komoot.io/api/?'+params.toString(),{headers:{Accept:'application/json'},signal:addressSuggestionController.signal});
  if(!response.ok)throw new Error('The map search service is temporarily unavailable.');
  const payload=await response.json();
  if(requestId!==addressSuggestionRequest)return;
  const features=(payload.features||[]).filter(feature=>{
   const country=String(feature.properties?.country||'').toLowerCase();
   const state=String(feature.properties?.state||'').toLowerCase();
   const coordinates=feature.geometry?.coordinates||[];
   const longitude=Number(coordinates[0]),latitude=Number(coordinates[1]);
   return (!country||country==='south africa')&&(!state||state==='limpopo')&&
    isWithinLimpopoSearchBounds(latitude,longitude);
  });
  if(/edison\s+nesengani/i.test(address)){
   features.unshift({
    type:'Feature',
    properties:{name:'Edison Nesengani Secondary School',street:'Edison Nesengani Street',locality:'Tshino',city:'Vuwani',state:'Limpopo',postcode:'0952',country:'South Africa'},
    geometry:{type:'Point',coordinates:[30.40396092,-23.11768559]}
   });
  }
  if(/(^|[^a-z])mpheni(?:\s+primary)?([^a-z]|$)/i.test(address)){
   for(let i=features.length-1;i>=0;i--){
    if(/mpheni/i.test(String(features[i].properties?.name||'')))features.splice(i,1);
   }
   features.unshift({
    type:'Feature',
    properties:{name:'Mpheni Primary School',street:'Madandila Street, Stand 451, Nesengani Tribal Authority',locality:'Tshino',city:'Vuwani',state:'Limpopo',postcode:'0952',country:'South Africa'},
    geometry:{type:'Point',coordinates:[30.409059,-23.114702]}
   });
  }
  renderCheckoutAddressSuggestions(features.slice(0,7),query);
 }catch(error){
  if(error.name==='AbortError'||requestId!==addressSuggestionRequest)return;
  list.innerHTML='<div class="address-suggestion-empty">Limpopo map suggestions are temporarily unavailable. You can still enter the address and place the pin manually.</div>';
  list.hidden=false;input.setAttribute('aria-expanded','true');
 }
}
function scheduleCheckoutAddressSuggestions(){
 if(addressSuggestionTimer)clearTimeout(addressSuggestionTimer);
 addressSuggestionTimer=setTimeout(searchCheckoutAddressSuggestions,450);
}
function selectCheckoutAddressSuggestion(index){
 const list=$('#checkoutAddressSuggestions'),feature=list?._features?.[index];
 if(!feature)return;
 const label=checkoutPlaceLabel(feature.properties||{});
 const coordinates=feature.geometry?.coordinates||[];
 const longitude=Number(coordinates[0]),latitude=Number(coordinates[1]);
 if(!Number.isFinite(latitude)||!Number.isFinite(longitude))return;
 $('#checkoutAddressLine').value=label.full;
 closeCheckoutAddressSuggestions();
 setCheckoutMapCoordinates(latitude,longitude);
 $('#checkoutMapStatus').textContent='Map location selected: '+label.full+'. Check the pin, then confirm it to calculate the driving fee.';
}
async function geocodeCheckoutAddress(){
 const address=$('#checkoutAddressLine').value.trim();
 if(address.length<3){$('#checkoutMapStatus').textContent='Enter at least 3 characters to search for a map location.';return;}
 const button=$('#checkoutFindAddress');button.disabled=true;
 try{
  await searchCheckoutAddressSuggestions();
  $('#checkoutMapStatus').textContent='Choose a matching place from the suggestions. If none is correct, place the pin manually on the map.';
 }finally{button.disabled=false;}
}
async function openCheckout(mode='guest'){
 if(!cart.length){showInfo('Your basket is empty','Add food items before continuing to checkout.');return;}
 if(!deliveryAddress?.area){closeCart();openDeliveryAddressDialog();return;}
 let accountUser=null,accountProfile=null;
 if(mode==='account'){
  const {data:{session}}=await db.auth.getSession();
  if(!session?.user){window.location.href='customer-account.html?return=checkout';return;}
  accountUser=session.user;
  const {data:profile,error:profileError}=await db.rpc('get_my_customer_profile');
  if(profileError){showInfo('Could not load your saved details','Please return to My Account, check your details and try again.');return;}
  accountProfile=profile||{};
  if(accountProfile.delivery_area){
   deliveryAddress={area:accountProfile.delivery_area,latitude:accountProfile.latitude??null,longitude:accountProfile.longitude??null};
   try{localStorage.setItem(DELIVERY_ADDRESS_KEY,JSON.stringify(deliveryAddress));}catch(e){}
   updateDeliveryLocationLabel();
   updateCartLocation();
  }
  history.replaceState({},'',window.location.pathname);
 }
 const f=$('#checkoutForm');
 checkoutPinConfirmed=false;checkoutQuote=null;checkoutQuoteRequestVersion+=1;
 guestCheckoutToken=(!DISTANCE_CHECKOUT_ENABLED||mode==='account')?null:(()=>{try{return sessionStorage.getItem(GUEST_CHECKOUT_TOKEN_KEY);}catch(e){return null;}})();
 const savedAddressReady=!!(accountProfile?.address_line&&accountProfile?.delivery_area);
 checkoutCoordinates={latitude:accountProfile?.latitude??deliveryAddress?.latitude??null,longitude:accountProfile?.longitude??deliveryAddress?.longitude??null};
 invalidateCheckoutQuote(true);
 f.elements.deliveryArea.value=accountProfile?.delivery_area||deliveryAddress.area;
 f.elements.customerName.value=accountProfile?.full_name||accountUser?.user_metadata?.full_name||'';
 f.elements.customerPhone.value=accountProfile?.phone||accountUser?.user_metadata?.phone||'';
 f.elements.customerEmail.value=accountProfile?.email||accountUser?.email||'';
 f.elements.addressLine.value=accountProfile?.address_line||'';
 f.elements.gateNumber.value=accountProfile?.gate_number||'';
 f.elements.deliveryInstructions.value='';
 f.elements.customerNote.value='';
 ['customerName','customerPhone','customerEmail','deliveryArea','addressLine','gateNumber'].forEach(name=>{
  f.elements[name].readOnly=mode==='account'&&savedAddressReady;
 });
 f.elements.customerEmail.readOnly=mode==='account';
 f.elements.customerNote.closest('label').hidden=mode==='account';
 document.querySelector('input[name="checkoutMode"][value="'+(mode==='account'?'account':'guest')+'"]').checked=true;
 const subtotal=cart.reduce((sum,item)=>sum+item.qty*item.price,0);
 $('#checkoutSubtotal').textContent=money(subtotal);
 $('#checkoutServiceFee').textContent='Calculating…';
 $('#checkoutDeliveryFee').textContent='Awaiting confirmed pin…';
 $('#checkoutTotal').textContent='Calculating…';
 checkoutFeeReady=false;checkoutBankReady=false;
 $('#placeOrderButton').disabled=true;
 $('#eftBankDetails').innerHTML='<p>Loading EFT bank details...</p>';
 $('#checkoutMessage').hidden=true;
 $('#placeOrderButton').textContent='Place order';
 closeCart();
 $('#checkoutConfirmPin').hidden=!DISTANCE_CHECKOUT_ENABLED;
 $('#checkoutRouteDistance').hidden=!DISTANCE_CHECKOUT_ENABLED;
 $('#checkoutDialog').showModal();
 initCheckoutMap();
 loadCheckoutDeliveryFee(subtotal);
 loadEftBankDetails();
}
async function placeCustomerOrder(event){
 event.preventDefault();
 const f=event.currentTarget,b=$('#placeOrderButton');
 if(!f.reportValidity())return;
 const fd=new FormData(f);
 const originalButtonText=b.textContent;
 if(DISTANCE_CHECKOUT_ENABLED&&(!checkoutPinConfirmed||!checkoutQuote||!Number.isFinite(Date.parse(checkoutQuote.expiresAt))||Date.parse(checkoutQuote.expiresAt)<=Date.now())){
  checkoutFeeReady=false;b.disabled=true;
  checkoutMessage('Your delivery quote is missing or expired. Recalculate the road-distance fee before placing the order.',true);
  if(checkoutPinConfirmed)await loadCheckoutDeliveryFee();
  return;
 }
 b.disabled=true;b.textContent='Placing order…';
 checkoutMessage('Submitting your order securely. Please keep this page open.');
 try{
  if(!db)throw new Error('The ordering service is unavailable. Refresh the page and try again.');
  if(currentCheckoutMode()==='account'){
   const {data:{session}}=await db.auth.getSession();
   if(!session?.user){window.location.href='customer-account.html?return=checkout';return;}
  }
  const destination=buildCheckoutDestination(f);
  const customerName=destination.recipientName;
  const customerPhone=destination.phone;
  const customerEmail=destination.email;
  const streetAddress=destination.addressLine;
  const gateNumber=String(fd.get('gateNumber')||'').trim();
  if(currentCheckoutMode()==='account'){
   const {error:profileSaveError}=await db.rpc('save_my_customer_profile',{
    p_full_name:customerName,p_phone:customerPhone,p_address_line:streetAddress,
    p_gate_number:gateNumber||null,p_delivery_area:destination.deliveryArea,
    p_latitude:checkoutCoordinates.latitude,p_longitude:checkoutCoordinates.longitude
   });
   if(profileSaveError)throw profileSaveError;
  }
  let data;
  if(DISTANCE_CHECKOUT_ENABLED){
   const items=cart.map(item=>({
    productId:String(item.id),
    quantity:item.qty,
    selectedOptions:Array.isArray(item.selectedOptions)?item.selectedOptions:[]
   }));
   data=await invokeDeliveryCheckout({
    action:'place_order',
    quoteId:checkoutQuote.quoteId,
    storeId:cart[0].store_id,
    addressId:null,
    destination,
    destinationConfirmation:{confirmed:true},
    items,
    guestCheckoutToken:currentCheckoutMode()==='account'?null:guestCheckoutToken,
    customerNote:String(fd.get('customerNote')||'').trim()||null
   });
  }else{
   const items=cart.map(item=>({product_id:item.id,quantity:item.qty}));
   const {data:legacyData,error}=await db.rpc('place_customer_order_eft',{
    p_customer_name:customerName,
    p_customer_phone:customerPhone,
    p_customer_email:customerEmail,
    p_address_line:streetAddress+(gateNumber?', Gate/Unit: '+gateNumber:''),
    p_delivery_area:destination.deliveryArea,
    p_delivery_instructions:String(fd.get('deliveryInstructions')||'').trim()||null,
    p_latitude:checkoutCoordinates.latitude,
    p_longitude:checkoutCoordinates.longitude,
    p_items:items,
    p_customer_note:String(fd.get('customerNote')||'').trim()||null
   });
   if(error)throw error;
   data=legacyData;
  }
  if(!data?.order_id||!data?.tracking_token)throw new Error('The order response was incomplete. Contact support before submitting again.');
  try{sessionStorage.setItem('dashExpressLastOrder',JSON.stringify({token:data.tracking_token,orderNumber:data.order_number}));}catch(e){}
  if(DISTANCE_CHECKOUT_ENABLED){try{sessionStorage.removeItem(GUEST_CHECKOUT_TOKEN_KEY);}catch(e){}}
  guestCheckoutToken=null;checkoutQuote=null;checkoutPinConfirmed=false;checkoutFeeReady=false;
  cart=[];saveCart();renderCart();
  $('#checkoutDialog').close();
  showInfo('Order #'+data.order_number+' awaiting payment','Transfer '+money(Number(data.total_cents||0)/100)+' to the Dash Express account using reference '+(data.payment_reference||('DASH-'+data.order_number))+'. Your order will only be sent to the food business after the payment has cleared and Dash Express verifies it. Bank details and the payment reference are available on your tracking page.','AWAITING EFT PAYMENT');
  const trackingLink=$('#trackOrderLink');trackingLink.href='track-order.html?token='+encodeURIComponent(data.tracking_token);trackingLink.hidden=false;
 }catch(err){
  console.error('Dash Express checkout failed:',err);
  if(String(err?.message||'').includes('DASH_ACCOUNT_EMAIL_EXISTS')){
   const node=$('#checkoutMessage');
   node.innerHTML='This email already has a Dash Express account. Please <a href="customer-account.html?return=checkout">sign in</a> to continue with your order. Your basket will be kept.';
   node.hidden=false;node.classList.add('error');node.setAttribute('role','alert');
  }else if(String(err?.message||'').includes('DASH_CUSTOMER_ACCOUNT_REQUIRED')){
   await db.auth.signOut();
   if(DISTANCE_CHECKOUT_ENABLED){checkoutQuote=null;checkoutPinConfirmed=false;checkoutFeeReady=false;}
   checkoutMessage('This account is registered for a Dash Express staff portal and cannot be used as a customer account. Your basket has been kept. Refresh the marketplace to continue as a guest, or sign in with a separate customer account.',true);
  }else{
   checkoutMessage(err.message||'We could not submit your order. Please try again.',true);
   if(DISTANCE_CHECKOUT_ENABLED&&/quote|price|stock|availability|service area|pricing policy|pickup location|expired|changed/i.test(String(err?.message||''))){
    checkoutQuote=null;checkoutFeeReady=false;b.disabled=true;
    const confirmButton=$('#checkoutConfirmPin');
    confirmButton.disabled=false;confirmButton.textContent='Recalculate road-distance fee';
    $('#checkoutRouteDistance').textContent='The previous quote is no longer valid. Recalculate the fee and review the updated total.';
   }
  }
 }finally{
  if($('#checkoutDialog').open){
   b.textContent=originalButtonText;
   b.disabled=!(checkoutFeeReady&&checkoutBankReady);
  }
 }
}
function updateCartLocation(){const label=$('#cartLocation');if(label)label.textContent=deliveryAddress?'Delivery area: '+formatDeliveryAddress(deliveryAddress):'Delivery area not selected';}
function openCart(){$('#overlay').hidden=false;$('#cartDrawer').classList.add('open');$('#cartDrawer').setAttribute('aria-hidden','false');document.body.classList.add('cart-open');updateCartLocation();$('#closeCart').focus();}
function closeCart(){$('#overlay').hidden=true;$('#cartDrawer').classList.remove('open');$('#cartDrawer').setAttribute('aria-hidden','true');document.body.classList.remove('cart-open');const focusTarget=$('#floatingBasketButton')||$('#openCart');focusTarget.focus();}
document.addEventListener('keydown',event=>{if(event.key==='Escape'&&$('#cartDrawer').classList.contains('open'))closeCart();});
$('#checkoutAddressLine').addEventListener('input',()=>{
 if(DISTANCE_CHECKOUT_ENABLED){
  invalidateCheckoutQuote(false);
  $('#checkoutConfirmPin').disabled=false;
  $('#checkoutConfirmPin').textContent='Calculate delivery fee';
 }
 $('#checkoutMapStatus').textContent=checkoutCoordinates.latitude!=null?'Written delivery location updated. Your map pin is unchanged; calculate the delivery fee again.':'Add a pin using GPS, map search or a tap on the map.';
 scheduleCheckoutAddressSuggestions();
});
$('#checkoutAddressSuggestions').addEventListener('click',event=>{
 const option=event.target.closest('[data-address-result]');
 if(option)selectCheckoutAddressSuggestion(Number(option.dataset.addressResult));
});
$('#checkoutAddressLine').addEventListener('keydown',event=>{
 if(event.key==='Escape')closeCheckoutAddressSuggestions();
});
document.addEventListener('click',event=>{
 if(!event.target.closest('.checkout-address-autocomplete'))closeCheckoutAddressSuggestions();
});
$('#checkoutArea').addEventListener('input',()=>{
 if(DISTANCE_CHECKOUT_ENABLED)invalidateCheckoutQuote(true);
 $('#checkoutMapStatus').textContent='Area updated. Check that the delivery pin is still in the right place, then confirm it again.';
});
$('#checkoutUseGps').addEventListener('click',useCheckoutGps);
$('#checkoutFindAddress').addEventListener('click',geocodeCheckoutAddress);
$('#deliveryArea').addEventListener('input',()=>{if($('#deliveryLatitude').value||$('#deliveryLongitude').value){$('#deliveryLatitude').value='';$('#deliveryLongitude').value='';$('#gpsPinStatus').textContent='Area changed. Add a new GPS pin if you want to update the location too.';}});
$('#deliveryAddressDialog').addEventListener('cancel',event=>event.preventDefault());
$('#deliveryAddressForm').addEventListener('submit',saveDeliveryAddress);
$('#useCurrentLocation').addEventListener('click',addCurrentLocationPin);
deliveryAddress=loadDeliveryAddress();
updateDeliveryLocationLabel();
updateCartLocation();
$('#year').textContent=new Date().getFullYear();
$('#openCart').addEventListener('click',openCart);
const floatingBasketButton=$('#floatingBasketButton');
if(floatingBasketButton)floatingBasketButton.addEventListener('click',openCart);
document.querySelectorAll('[data-floating-nav]').forEach(link=>{
 link.addEventListener('click',()=>{
  document.querySelectorAll('[data-floating-nav]').forEach(item=>{
   item.classList.remove('is-active');
   item.removeAttribute('aria-current');
  });
  link.classList.add('is-active');
  link.setAttribute('aria-current','page');
 });
});

$('#closeCart').addEventListener('click',closeCart);
$('#overlay').addEventListener('click',closeCart);
$('#changeLocation').addEventListener('click',openDeliveryAddressDialog);
$('#checkoutButton').addEventListener('click',openCheckout);
$('#checkoutForm').addEventListener('submit',placeCustomerOrder);
$('#checkoutArea').addEventListener('change',()=>loadCheckoutDeliveryFee());
if(DISTANCE_CHECKOUT_ENABLED){
 $('#checkoutConfirmPin').hidden=false;
 $('#checkoutRouteDistance').hidden=false;
 $('#checkoutConfirmPin').addEventListener('click',()=>{
  if(!Number.isFinite(checkoutCoordinates.latitude)||!Number.isFinite(checkoutCoordinates.longitude)){
   checkoutMessage('Set a valid delivery pin on the map before confirming it.',true);
   return;
  }
  checkoutPinConfirmed=true;
  $('#checkoutMapStatus').textContent='Delivery point confirmed. Calculating the driving route…';
  loadCheckoutDeliveryFee();
 });
}else{
 $('#checkoutConfirmPin').hidden=true;
 $('#checkoutRouteDistance').hidden=true;
}
$('#closeCheckout').addEventListener('click',()=>$('#checkoutDialog').close());
document.querySelectorAll('input[name="checkoutMode"]').forEach(input=>input.addEventListener('change',updateCheckoutMode));
renderCategories();
renderAll();
renderCart();
async function initialiseMarketplace(){
 if(db){
  const {data:{session}}=await db.auth.getSession();
  if(session?.user){
   const {data:isCustomer,error:roleError}=await db.rpc('is_customer_account');
   if(!roleError&&isCustomer!==true){
    await db.auth.signOut();
   }
  }
 }
 await loadMarketplaceData();
 if(new URLSearchParams(window.location.search).get('checkout')==='account')openCheckout('account');
}
initialiseMarketplace();
