const categories=[['All','ALL'],['Burgers','BURG'],['Pizza','PIZZA'],['Chicken','CHICK'],['Traditional meals','MEALS'],['Kota & local','KOTA'],['Drinks & desserts','DRINKS']];
const stores=[
 {id:1,name:'Neighbourhood Kitchen',type:'Traditional meals',desc:'Home-style plates and local favourites',time:'25–40 min',rating:'4.8',visual:'NK',bg:'#F5F5F5',tag:'LOCAL FAVOURITE',kind:'RESTAURANT'},
 {id:2,name:'Flame & Bun',type:'Burgers',desc:'Fresh burgers, chips and combo meals',time:'20–35 min',rating:'4.7',visual:'F&B',bg:'#F5F5F5',tag:'POPULAR',kind:'TAKEAWAY'},
 {id:3,name:'Mama T’s Kitchen',type:'Traditional meals',desc:'Homemade meals prepared to order',time:'30–45 min',rating:'4.9',visual:'MT',bg:'#F5F5F5',tag:'HOME KITCHEN',kind:'HOME-BASED VENDOR'},
 {id:4,name:'Township Chicken Spot',type:'Chicken',desc:'Grilled chicken, wings and sides',time:'25–40 min',rating:'4.8',visual:'TCS',bg:'#F5F5F5',tag:'FRESHLY PREPARED',kind:'TAKEAWAY'},
 {id:5,name:'Stone Oven Pizza',type:'Pizza',desc:'Pizzas made fresh when you order',time:'30–45 min',rating:'4.6',visual:'SOP',bg:'#F5F5F5',tag:'MADE TO ORDER',kind:'RESTAURANT'},
 {id:6,name:'Kota Corner',type:'Kota & local',desc:'Kotas, chips and township street food',time:'20–35 min',rating:'4.7',visual:'KC',bg:'#F5F5F5',tag:'LOCAL PICK',kind:'HOME-BASED VENDOR'}
];
const products=[
 {id:101,name:'Classic beef burger',store:'Flame & Bun',price:65.00,visual:'BURGER',category:'Burgers'},
 {id:102,name:'Chicken and pap plate',store:'Mama T’s Kitchen',price:78.00,visual:'CHICKEN & PAP',category:'Traditional meals'},
 {id:103,name:'Hot wings (6 pieces)',store:'Township Chicken Spot',price:59.00,visual:'WINGS',category:'Chicken'},
 {id:104,name:'Margherita pizza',store:'Stone Oven Pizza',price:89.00,visual:'PIZZA',category:'Pizza'},
 {id:105,name:'Classic kota',store:'Kota Corner',price:45.00,visual:'KOTA',category:'Kota & local'},
 {id:106,name:'Beef stew and dumpling',store:'Neighbourhood Kitchen',price:85.00,visual:'STEW',category:'Traditional meals'},
 {id:107,name:'Cheese burger combo',store:'Flame & Bun',price:92.00,visual:'COMBO',category:'Burgers'},
 {id:108,name:'Chocolate milkshake',store:'Township Chicken Spot',price:38.00,visual:'SHAKE',category:'Drinks & desserts'}
];
let activeCategory='All';let cart=[];
function loadCart(){try{const saved=JSON.parse(localStorage.getItem(CART_KEY)||'[]');if(!Array.isArray(saved))return [];return saved.map(item=>{const product=products.find(p=>p.id===Number(item.id));const qty=Math.floor(Number(item.qty));return product&&qty>0?{...product,qty}:null;}).filter(Boolean);}catch(error){return [];}}
function saveCart(){try{localStorage.setItem(CART_KEY,JSON.stringify(cart.map(({id,qty})=>({id,qty}))));}catch(error){}}
const DELIVERY_ADDRESS_KEY='dashExpressDeliveryAddress';
const CART_KEY='dashExpressCart';
let deliveryAddress=null;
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
function saveDeliveryAddress(event){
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
}
const $=s=>document.querySelector(s);const money=n=>'R'+n.toFixed(2);
function renderCategories(){const categoryList=$('#categoryList');if(!categoryList)return;categoryList.innerHTML=categories.map(([name,icon])=>`<button class="category-card ${activeCategory===name?'active':''}" data-category="${name}"><span class="category-icon">${icon}</span><strong>${name}</strong></button>`).join('');document.querySelectorAll('[data-category]').forEach(b=>b.addEventListener('click',()=>{activeCategory=b.dataset.category;renderCategories();renderAll()}));}
function renderStores(){const filtered=stores;$('#storeGrid').innerHTML=filtered.length?filtered.map(s=>`<article class="store-card"><div class="store-visual" style="background:${s.bg}"><span class="store-badge">${s.tag}</span><span class="store-kind">${s.kind}</span><strong>${s.visual}</strong></div><div class="store-info"><h3>${s.name}</h3><p>${s.desc}</p><div class="store-meta"><span>Rating <b>${s.rating}</b> · ${s.time}</span></div></div></article>`).join(''):'<p class="muted">No restaurants match your search. Try another category or search term.</p>';}
function renderProducts(){const filtered=products;$('#productGrid').innerHTML=filtered.length?filtered.map(p=>`<article class="product-card"><div class="product-visual">${p.visual}</div><div class="product-info"><small>${p.store}</small><h3>${p.name}</h3><div class="product-bottom"><strong>${money(p.price)}</strong><button class="add-button" data-add="${p.id}">+ Add</button></div></div></article>`).join(''):'<p class="muted">No matching dishes found.</p>';document.querySelectorAll('[data-add]').forEach(b=>b.addEventListener('click',()=>addToCart(Number(b.dataset.add))));}
function renderAll(){renderStores();renderProducts()}
function addToCart(id){const p=products.find(x=>x.id===id);if(!p)return;const line=cart.find(x=>x.id===id);if(line)line.qty++;else cart.push({...p,qty:1});saveCart();renderCart();}
function changeQty(id,delta){const line=cart.find(x=>x.id===id);if(!line)return;line.qty+=delta;if(line.qty<=0)cart=cart.filter(x=>x.id!==id);saveCart();renderCart()}
function renderCart(){const count=cart.reduce((n,x)=>n+x.qty,0);const total=cart.reduce((n,x)=>n+x.qty*x.price,0);$('#cartCount').textContent=count;$('#subtotal').textContent=money(total);$('#checkoutButton').disabled=count===0;$('#openCart').setAttribute('aria-label','Open basket, '+count+' '+(count===1?'item':'items'));$('#cartItems').innerHTML=count?cart.map(x=>`<div class="cart-line"><div><strong>${x.name}</strong><small>${x.store} · ${money(x.price)} each</small></div><div class="qty"><button data-qty="${x.id}" data-delta="-1">−</button><strong>${x.qty}</strong><button data-qty="${x.id}" data-delta="1">+</button></div></div>`).join(''):'<div class="empty-cart">Your basket is empty.<br/><span>Find your next meal nearby.</span></div>';document.querySelectorAll('[data-qty]').forEach(b=>b.addEventListener('click',()=>changeQty(Number(b.dataset.qty),Number(b.dataset.delta))));}
function showInfo(title,text,eyebrow='NEXT DEVELOPMENT PHASE'){$('#dialogTitle').textContent=title;$('#dialogText').textContent=text;$('#dialogEyebrow').textContent=eyebrow;$('#infoDialog').showModal()}
function updateCartLocation(){const label=$('#cartLocation');if(label)label.textContent=deliveryAddress?'Delivery area: '+formatDeliveryAddress(deliveryAddress):'Delivery area not selected';}
function openCart(){$('#overlay').hidden=false;$('#cartDrawer').classList.add('open');$('#cartDrawer').setAttribute('aria-hidden','false');document.body.classList.add('cart-open');updateCartLocation();$('#closeCart').focus();}
function closeCart(){$('#overlay').hidden=true;$('#cartDrawer').classList.remove('open');$('#cartDrawer').setAttribute('aria-hidden','true');document.body.classList.remove('cart-open');$('#openCart').focus();}
document.addEventListener('keydown',event=>{if(event.key==='Escape'&&$('#cartDrawer').classList.contains('open'))closeCart();});
$('#deliveryArea').addEventListener('input',()=>{if($('#deliveryLatitude').value||$('#deliveryLongitude').value){$('#deliveryLatitude').value='';$('#deliveryLongitude').value='';$('#gpsPinStatus').textContent='Area changed. Add a new GPS pin if you want to update the location too.';}});
$('#deliveryAddressDialog').addEventListener('cancel',event=>event.preventDefault());$('#deliveryAddressForm').addEventListener('submit',saveDeliveryAddress);$('#useCurrentLocation').addEventListener('click',addCurrentLocationPin);deliveryAddress=loadDeliveryAddress();updateDeliveryLocationLabel();updateCartLocation();cart=loadCart();if(!deliveryAddress)openDeliveryAddressDialog();$('#openCart').addEventListener('click',openCart);$('#closeCart').addEventListener('click',closeCart);$('#overlay').addEventListener('click',closeCart);$('#changeLocation').addEventListener('click',openDeliveryAddressDialog);$('#checkoutButton').addEventListener('click',()=>showInfo('Checkout is not connected yet',deliveryAddress?'Selected area: '+formatDeliveryAddress(deliveryAddress)+'. The next development phase will connect this area to a real order and delivery workflow. Your demo basket is still available.':'Please enter a delivery address before checkout.','DEMO CHECKOUT'));$('#year').textContent=new Date().getFullYear();renderCategories();renderAll();renderCart();