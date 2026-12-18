const categories=[['All','ALL'],['Burgers','BURG'],['Pizza','PIZZA'],['Chicken','CHICK'],['Traditional meals','MEALS'],['Kota & local','KOTA'],['Drinks & desserts','DRINKS']];
const stores=[
 {id:1,name:'Neighbourhood Kitchen',type:'Traditional meals',desc:'Home-style plates and local favourites',time:'25–40 min',fee:'From R18',rating:'4.8',visual:'NK',bg:'#F5F5F5',tag:'LOCAL FAVOURITE',kind:'RESTAURANT'},
 {id:2,name:'Flame & Bun',type:'Burgers',desc:'Fresh burgers, chips and combo meals',time:'20–35 min',fee:'From R18',rating:'4.7',visual:'F&B',bg:'#F5F5F5',tag:'POPULAR',kind:'TAKEAWAY'},
 {id:3,name:'Mama T’s Kitchen',type:'Traditional meals',desc:'Homemade meals prepared to order',time:'30–45 min',fee:'From R20',rating:'4.9',visual:'MT',bg:'#F5F5F5',tag:'HOME KITCHEN',kind:'HOME-BASED VENDOR'},
 {id:4,name:'Township Chicken Spot',type:'Chicken',desc:'Grilled chicken, wings and sides',time:'25–40 min',fee:'From R20',rating:'4.8',visual:'TCS',bg:'#F5F5F5',tag:'FRESHLY PREPARED',kind:'TAKEAWAY'},
 {id:5,name:'Stone Oven Pizza',type:'Pizza',desc:'Pizzas made fresh when you order',time:'30–45 min',fee:'From R22',rating:'4.6',visual:'SOP',bg:'#F5F5F5',tag:'MADE TO ORDER',kind:'RESTAURANT'},
 {id:6,name:'Kota Corner',type:'Kota & local',desc:'Kotas, chips and township street food',time:'20–35 min',fee:'From R18',rating:'4.7',visual:'KC',bg:'#F5F5F5',tag:'LOCAL PICK',kind:'HOME-BASED VENDOR'}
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
const DELIVERY_ADDRESS_KEY='dashExpressDeliveryAddress';
let deliveryAddress=null;
function formatDeliveryAddress(address){return [address.street,address.area].filter(Boolean).join(', ');}
function loadDeliveryAddress(){
  try{const saved=localStorage.getItem(DELIVERY_ADDRESS_KEY);if(!saved)return null;const parsed=JSON.parse(saved);return parsed&&parsed.street&&parsed.area?parsed:null;}catch(error){return null;}
}
function updateDeliveryLocationLabel(){
  const label=$('#locationLabel');
  if(label)label.textContent=deliveryAddress?formatDeliveryAddress(deliveryAddress):'Address required';
}
function openDeliveryAddressDialog(){
  const form=$('#deliveryAddressForm');
  if(deliveryAddress){
    $('#deliveryStreet').value=deliveryAddress.street||'';
    $('#deliveryArea').value=deliveryAddress.area||'';
    $('#deliveryLandmark').value=deliveryAddress.landmark||'';
    $('#deliveryLatitude').value=deliveryAddress.latitude??'';
    $('#deliveryLongitude').value=deliveryAddress.longitude??'';
    $('#mapPinStatus').textContent=deliveryAddress.latitude!=null?'Map pin saved.':'You can continue without sharing your GPS location.';
  }else{
    form.reset();
    $('#mapPinStatus').textContent='You can continue without sharing your GPS location.';
  }
  $('#addressFormError').hidden=true;
  const dialog=$('#deliveryAddressDialog');
  if(!dialog.open)dialog.showModal();
}
function saveDeliveryAddress(event){
  event.preventDefault();
  const street=$('#deliveryStreet').value.trim();
  const area=$('#deliveryArea').value.trim();
  if(!street||!area){$('#addressFormError').textContent='Enter both the street or location description and your village, suburb or town.';$('#addressFormError').hidden=false;return;}
  const address={street,area,landmark:$('#deliveryLandmark').value.trim(),latitude:$('#deliveryLatitude').value?Number($('#deliveryLatitude').value):null,longitude:$('#deliveryLongitude').value?Number($('#deliveryLongitude').value):null,updatedAt:new Date().toISOString()};
  try{localStorage.setItem(DELIVERY_ADDRESS_KEY,JSON.stringify(address));}
  catch(error){$('#addressFormError').textContent='This browser could not save your address. Check your browser storage settings and try again.';$('#addressFormError').hidden=false;return;}
  deliveryAddress=address;
  updateDeliveryLocationLabel();
  $('#deliveryAddressDialog').close();
}
function addCurrentLocationPin(){
  const status=$('#mapPinStatus');
  if(!navigator.geolocation){status.textContent='Location services are not available in this browser. You can continue without a map pin.';return;}
  status.textContent='Requesting location permission…';
  navigator.geolocation.getCurrentPosition(position=>{
    $('#deliveryLatitude').value=position.coords.latitude;
    $('#deliveryLongitude').value=position.coords.longitude;
    status.textContent='Map pin added. Your written address is still required.';
  },error=>{
    status.textContent=error.code===1?'Location permission was declined. You can continue without a map pin.':'Could not get your location. You can continue without a map pin.';
  },{enableHighAccuracy:true,timeout:12000,maximumAge:60000});
}
const $=s=>document.querySelector(s);const money=n=>'R'+n.toFixed(2);
function renderCategories(){const categoryList=$('#categoryList');if(!categoryList)return;categoryList.innerHTML=categories.map(([name,icon])=>`<button class="category-card ${activeCategory===name?'active':''}" data-category="${name}"><span class="category-icon">${icon}</span><strong>${name}</strong></button>`).join('');document.querySelectorAll('[data-category]').forEach(b=>b.addEventListener('click',()=>{activeCategory=b.dataset.category;renderCategories();renderAll()}));}
function renderStores(){const q=$('#searchInput').value.toLowerCase();const filtered=stores.filter(s=>(activeCategory==='All'||s.type===activeCategory)&&(`${s.name} ${s.type} ${s.desc}`).toLowerCase().includes(q));$('#storeCount').textContent=`${filtered.length} ${filtered.length===1?'restaurant':'restaurants'}` ;$('#storeGrid').innerHTML=filtered.length?filtered.map(s=>`<article class="store-card"><div class="store-visual" style="background:${s.bg}"><small>${s.tag}</small><span class="store-kind">${s.kind}</span><strong>${s.visual}</strong></div><div class="store-info"><h3>${s.name}</h3><p>${s.desc}</p><div class="store-meta"><span>Rating <b>${s.rating}</b> · ${s.time}</span><span>${s.fee}</span></div></div></article>`).join(''):'<p class="muted">No restaurants match your search. Try another category or search term.</p>';}
function renderProducts(){const q=$('#searchInput').value.toLowerCase();const filtered=products.filter(p=>(activeCategory==='All'||p.category===activeCategory)&&(`${p.name} ${p.store} ${p.category}`).toLowerCase().includes(q));$('#productGrid').innerHTML=filtered.length?filtered.map(p=>`<article class="product-card"><div class="product-visual">${p.visual}</div><div class="product-info"><small>${p.store}</small><h3>${p.name}</h3><div class="product-bottom"><strong>${money(p.price)}</strong><button class="add-button" data-add="${p.id}">+ Add</button></div></div></article>`).join(''):'<p class="muted">No matching dishes found.</p>';document.querySelectorAll('[data-add]').forEach(b=>b.addEventListener('click',()=>addToCart(Number(b.dataset.add))));}
function renderAll(){renderStores();renderProducts()}
function addToCart(id){const p=products.find(x=>x.id===id);const line=cart.find(x=>x.id===id);if(line)line.qty++;else cart.push({...p,qty:1});renderCart();}
function changeQty(id,delta){const line=cart.find(x=>x.id===id);if(!line)return;line.qty+=delta;if(line.qty<=0)cart=cart.filter(x=>x.id!==id);renderCart()}
function renderCart(){const count=cart.reduce((n,x)=>n+x.qty,0);const total=cart.reduce((n,x)=>n+x.qty*x.price,0);$('#cartCount').textContent=count;$('#subtotal').textContent=money(total);$('#checkoutButton').disabled=count===0;$('#cartItems').innerHTML=count?cart.map(x=>`<div class="cart-line"><div><strong>${x.name}</strong><small>${x.store} · ${money(x.price)} each</small></div><div class="qty"><button data-qty="${x.id}" data-delta="-1">−</button><strong>${x.qty}</strong><button data-qty="${x.id}" data-delta="1">+</button></div></div>`).join(''):'<div class="empty-cart">Your basket is empty.<br/><span>Find your next meal nearby.</span></div>';document.querySelectorAll('[data-qty]').forEach(b=>b.addEventListener('click',()=>changeQty(Number(b.dataset.qty),Number(b.dataset.delta))));}
function showInfo(title,text,eyebrow='NEXT DEVELOPMENT PHASE'){$('#dialogTitle').textContent=title;$('#dialogText').textContent=text;$('#dialogEyebrow').textContent=eyebrow;$('#infoDialog').showModal()}
function openCart(){$('#overlay').hidden=false;$('#cartDrawer').classList.add('open');$('#cartDrawer').setAttribute('aria-hidden','false')}
function closeCart(){$('#overlay').hidden=true;$('#cartDrawer').classList.remove('open');$('#cartDrawer').setAttribute('aria-hidden','true')}
$('#deliveryAddressDialog').addEventListener('cancel',event=>event.preventDefault());$('#deliveryAddressForm').addEventListener('submit',saveDeliveryAddress);$('#useCurrentLocation').addEventListener('click',addCurrentLocationPin);deliveryAddress=loadDeliveryAddress();updateDeliveryLocationLabel();if(!deliveryAddress)openDeliveryAddressDialog();$('#searchInput').addEventListener('input',renderAll);$('#clearFilters').addEventListener('click',()=>{activeCategory='All';$('#searchInput').value='';renderCategories();renderAll()});$('#openCart').addEventListener('click',openCart);$('#closeCart').addEventListener('click',closeCart);$('#overlay').addEventListener('click',closeCart);$('#changeLocation').addEventListener('click',openDeliveryAddressDialog);$('#checkoutButton').addEventListener('click',()=>showInfo('Checkout is not connected yet',deliveryAddress?'Delivery address: '+formatDeliveryAddress(deliveryAddress)+(deliveryAddress.landmark?' (Landmark: '+deliveryAddress.landmark+')':'')+'. The next development phase will connect this saved address to a real order and delivery workflow. Your demo basket is still available.':'Please enter a delivery address before checkout.','DEMO CHECKOUT'));$('#year').textContent=new Date().getFullYear();renderCategories();renderAll();renderCart();