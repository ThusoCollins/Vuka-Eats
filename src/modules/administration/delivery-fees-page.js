import { createAdminOperationsService } from './admin-operations-service.js';

(function(){
const adminOperationsService=createAdminOperationsService(window.vukaSupabase);
const db=window.vukaSupabase,$=s=>document.querySelector(s),money=c=>'R'+(Number(c||0)/100).toFixed(2);
let fees=[],map=null,marker=null,editingId=null;
function message(node,text,error=false){node.textContent=text;node.style.color=error?'#a33':'#048B4A';}
function escapeText(s){return String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function setCoordinates(lat,lng,pan=true){
 $('#areaLatitude').value=Number(lat).toFixed(7);$('#areaLongitude').value=Number(lng).toFixed(7);
 $('#mapStatus').textContent='Centre pin: '+Number(lat).toFixed(5)+', '+Number(lng).toFixed(5);
 if(!window.L)return;
 initMap();
 const point=[Number(lat),Number(lng)];
 if(!marker)marker=L.marker(point,{draggable:true}).addTo(map);
 else marker.setLatLng(point);
 marker.off('dragend').on('dragend',()=>{const p=marker.getLatLng();setCoordinates(p.lat,p.lng,false);});
 if(pan)map.setView(point,14);
}
function initMap(){
 if(!window.L||map)return;
 map=L.map('deliveryAreaMap').setView([-23.5,29.5],6);
 L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',{maxZoom:19,attribution:'© OpenStreetMap contributors'}).addTo(map);
 map.on('click',e=>setCoordinates(e.latlng.lat,e.latlng.lng));
 setTimeout(()=>map.invalidateSize(),100);
}
function clearForm(){
 editingId=null;$('#feeForm').reset();$('#feeForm').elements.active.checked=true;
 $('#mapStatus').textContent='Click the map or drag the pin to set the area centre.';
 if(marker){map.removeLayer(marker);marker=null;}
 if(map)map.setView([-23.5,29.5],6);
 $('#saveFee').textContent='Save delivery area';
}
function renderFees(){
 $('#feeList').innerHTML=fees.length?fees.map(f=>'<div class="fee-row"><div><strong>'+escapeText(f.area_name)+'</strong><small>'+money(f.fee_cents)+' delivery fee · <span class="'+(f.is_active?'':'inactive')+'">'+(f.is_active?'Active':'Inactive')+'</span> · '+(f.centre_latitude!=null&&f.centre_longitude!=null?'Centre configured':'<span class="inactive">Centre required</span>')+'</small></div><div class="fee-actions"><button class="secondary" data-edit="'+escapeText(f.id)+'">Edit</button></div></div>').join(''):'<p class="empty">No delivery areas have been configured yet.</p>';
 document.querySelectorAll('[data-edit]').forEach(b=>b.addEventListener('click',()=>editArea(b.dataset.edit)));
}
function editArea(id){
 const f=fees.find(x=>x.id===id);if(!f)return;
 editingId=id;$('#feeForm').elements.area.value=f.area_name;$('#feeForm').elements.fee.value=(f.fee_cents/100).toFixed(2);$('#feeForm').elements.active.checked=f.is_active;
 if(f.centre_latitude!=null&&f.centre_longitude!=null)setCoordinates(f.centre_latitude,f.centre_longitude);
 else{$('#areaLatitude').value='';$('#areaLongitude').value='';$('#mapStatus').textContent='This area has no centre yet. Click the map to place one.';initMap();}
 $('#saveFee').textContent='Update delivery area';window.scrollTo({top:0,behavior:'smooth'});setTimeout(()=>map&&map.invalidateSize(),150);
}
async function loadFees(){const {data,error}=await adminOperationsService.listDeliveryAreaFees();if(error)throw error;fees=Array.isArray(data)?data:[];renderFees();}
async function showDashboard(){
 const {data,error:sessionError}=await db.auth.getSession();
 if(sessionError){$('#loginPanel').hidden=false;message($('#loginMessage'),sessionError.message,true);return;}
  if(!data.session){$('#loginPanel').hidden=false;$('#dashboard').hidden=true;return;}
 const access=await window.vukaAdminAccess(data.session);
 if(!access.authorized){
  $('#loginPanel').hidden=false;$('#dashboard').hidden=true;
  message($('#loginMessage'),access.reason==='verification_error'?'Could not verify administrator access: '+access.error.message:access.reason==='not_admin'?'This account does not have administrator permission.':'Your administrator session has expired. Please sign in again.',true);
  return;
 }
 $('#loginPanel').hidden=true;$('#dashboard').hidden=false;initMap();
 try{await loadFees();}
 catch(error){message($('#formMessage'),'Administrator access is valid, but delivery areas could not be loaded: '+error.message,true);}
}
$('#loginForm').addEventListener('submit',async e=>{e.preventDefault();const f=e.currentTarget,b=f.querySelector('button');b.disabled=true;message($('#loginMessage'),'Signing in...');const {error}=await db.auth.signInWithPassword({email:f.elements.email.value.trim(),password:f.elements.password.value});b.disabled=false;if(error){message($('#loginMessage'),error.message,true);return;}await showDashboard();});
$('#feeForm').addEventListener('submit',async e=>{
 e.preventDefault();const f=e.currentTarget,b=$('#saveFee');b.disabled=true;
 try{
  const lat=$('#areaLatitude').value===''?null:Number($('#areaLatitude').value),lng=$('#areaLongitude').value===''?null:Number($('#areaLongitude').value);
  if(lat===null||lng===null||!Number.isFinite(lat)||!Number.isFinite(lng)||lat< -90||lat>90||lng< -180||lng>180)throw new Error('Set a valid centre pin on the map or enter both coordinates.');
  const cents=Math.round(Number(f.elements.fee.value)*100);
  const {data:id,error}=await adminOperationsService.saveDeliveryAreaFee(f.elements.area.value.trim(),cents,f.elements.active.checked);
  if(error)throw error;
  const {error:centreError}=await adminOperationsService.updateDeliveryAreaCentre(id,lat,lng);
  if(centreError)throw new Error('The delivery fee was saved, but the centre could not be saved: '+centreError.message);
  message($('#formMessage'),'Delivery area and centre saved. Eligible restaurants can now request this area.');
  clearForm();await loadFees();
 }catch(err){message($('#formMessage'),err.message,true);}finally{b.disabled=false;}
});
$('#useAdminGps').addEventListener('click',()=>{
 if(!navigator.geolocation){message($('#formMessage'),'GPS is not available in this browser.',true);return;}
 $('#mapStatus').textContent='Getting current GPS location…';
 navigator.geolocation.getCurrentPosition(p=>setCoordinates(p.coords.latitude,p.coords.longitude),e=>message($('#formMessage'),e.message||'Could not obtain GPS location.',true),{enableHighAccuracy:true,timeout:15000,maximumAge:60000});
});
$('#clearForm').addEventListener('click',clearForm);
$('#refresh').addEventListener('click',()=>loadFees().catch(e=>message($('#formMessage'),e.message,true)));
$('#signOut').addEventListener('click',async()=>{await db.auth.signOut();$('#dashboard').hidden=true;$('#loginPanel').hidden=false;});
showDashboard();
})();