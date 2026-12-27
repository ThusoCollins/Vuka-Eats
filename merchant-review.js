(function(){
const db=window.vukaSupabase,$=id=>document.getElementById(id);
const authPanel=$('authPanel'),workspace=$('workspace'),authMessage=$('authMessage');
function note(node,text,error){node.textContent=text;node.className='notice'+(error?' error':'');}
function esc(value){return String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function nice(value){return String(value||'').replaceAll('_',' ').replace(/\b\w/g,c=>c.toUpperCase());}
async function checkAdmin(session){
if(!session){authPanel.hidden=false;workspace.hidden=true;return;}
const {data,error}=await db.from('users').select('role,full_name').eq('id',session.user.id).single();
if(error||data?.role!=='admin'){authPanel.hidden=false;workspace.hidden=true;note(authMessage,'This account does not have administrator access.',true);await db.auth.signOut();return;}
authPanel.hidden=true;workspace.hidden=false;$('adminIdentity').textContent='Signed in as '+(data.full_name||session.user.email)+' (administrator)';await loadApplications();await Promise.all([loadDeliveryAreaRequests(),loadDeliveryAreaNotifications(),loadRadiusSettings()]);
}

async function loadDeliveryAreaRequests(){
 note($('deliveryAreaReviewMessage'),'Loading delivery-area requests…');
 const {data,error}=await db.rpc('admin_list_store_service_area_requests');
 if(error){note($('deliveryAreaReviewMessage'),'Could not load delivery-area requests: '+error.message,true);return;}
 const rows=Array.isArray(data)?data:[];
 note($('deliveryAreaReviewMessage'),rows.length+' delivery-area request(s) require review.');
 $('deliveryAreaRequests').innerHTML=rows.length?rows.map(r=>{
  let actions='';
  if(r.status==='pending_approval')actions='<button class="primary" data-area-decision="approve" data-store="'+esc(r.store_id)+'" data-area="'+esc(r.area_id)+'">Approve area</button><button class="secondary danger" data-area-decision="reject" data-store="'+esc(r.store_id)+'" data-area="'+esc(r.area_id)+'">Reject request</button>';
  else actions='<button class="primary" data-area-decision="restore" data-store="'+esc(r.store_id)+'" data-area="'+esc(r.area_id)+'">Restore area</button><button class="secondary" data-area-decision="restrict" data-store="'+esc(r.store_id)+'" data-area="'+esc(r.area_id)+'">Keep restricted</button><button class="secondary danger" data-area-decision="confirm_removal" data-store="'+esc(r.store_id)+'" data-area="'+esc(r.area_id)+'">Confirm removal</button>';
  return '<article class="application"><div style="display:flex;justify-content:space-between;gap:12px;align-items:start;flex-wrap:wrap"><div><h2 style="margin:0 0 6px">'+esc(r.store_name)+'</h2><span class="status">'+esc(nice(r.status))+'</span></div><span class="muted">'+esc(new Date(r.requested_at||r.updated_at).toLocaleString('en-ZA'))+'</span></div><div class="grid"><div class="detail"><strong>Restaurant owner</strong>'+esc(r.merchant_name)+'</div><div class="detail"><strong>Delivery area</strong>'+esc(r.area_name)+(r.is_primary?' · Primary area':'')+'</div><div class="detail"><strong>Request status</strong>'+esc(nice(r.status))+'</div><div class="detail"><strong>Owner action time</strong>'+esc(r.suspended_at?new Date(r.suspended_at).toLocaleString('en-ZA'):'Not supplied')+'</div>'+(r.review_note?'<div class="detail" style="grid-column:1/-1"><strong>Previous review note</strong>'+esc(r.review_note)+'</div>':'')+'</div><div class="actions">'+actions+'</div></article>';
 }).join(''):'<p class="muted">No delivery-area requests are awaiting review.</p>';
}
async function loadDeliveryAreaNotifications(){
 const box=$('deliveryAreaNotifications');
 const {data,error}=await db.rpc('admin_get_delivery_area_notifications');
 if(error){box.innerHTML='<p class="notice error">Could not load notifications: '+esc(error.message)+'</p>';return;}
 const rows=Array.isArray(data)?data:[];
 box.innerHTML=rows.length?rows.map(n=>'<article class="application"><div style="display:flex;justify-content:space-between;gap:12px;align-items:start;flex-wrap:wrap"><strong>'+esc(n.title)+'</strong><span class="muted">'+esc(new Date(n.created_at).toLocaleString('en-ZA'))+'</span></div><p class="muted">'+esc(n.message)+'</p>'+(n.read_at?'<span class="status">Read</span>':'<button class="secondary" data-read-area-notification="'+esc(n.id)+'">Mark as read</button>')+'</article>').join(''):'<p class="muted">No delivery-area notifications.</p>';
}
async function reviewDeliveryArea(button){
 const decision=button.dataset.areaDecision;
 const reason=(decision==='reject'||decision==='restrict'||decision==='confirm_removal')?prompt('Enter a reason for this decision (optional):'):null;
 if(reason===null&&['reject','restrict','confirm_removal'].includes(decision))return;
 const prompts={approve:'Approve this restaurant delivery area?',restore:'Restore this delivery area now? The restaurant owner will be notified.'};
 if(prompts[decision]&&!confirm(prompts[decision]))return;
 button.disabled=true;
 const {error}=await db.rpc('admin_review_store_service_area',{p_store_id:button.dataset.store,p_delivery_area_fee_id:button.dataset.area,p_decision:decision,p_reason:reason?.trim()||null});
 if(error){note($('deliveryAreaReviewMessage'),'Decision failed: '+error.message,true);button.disabled=false;return;}
 note($('deliveryAreaReviewMessage'),'Delivery-area decision saved: '+nice(decision)+'.');
 await Promise.all([loadDeliveryAreaRequests(),loadDeliveryAreaNotifications()]);
}

 
let radiusStores=[],radiusMap=null,radiusMarker=null;
function setRadiusMapPin(lat,lng){
 const point=[Number(lat),Number(lng)];
 if(!window.L)return;
 if(!radiusMap){
  radiusMap=L.map('adminDeliveryRadiusMap').setView(point,13);
  L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',{maxZoom:19,attribution:'© OpenStreetMap contributors'}).addTo(radiusMap);
  radiusMap.on('click',e=>applyRadiusMapPoint(e.latlng.lat,e.latlng.lng));
 }
 if(!radiusMarker)radiusMarker=L.marker(point,{draggable:true}).addTo(radiusMap);
 else radiusMarker.setLatLng(point);
 radiusMarker.off('dragend').on('dragend',()=>{const p=radiusMarker.getLatLng();applyRadiusMapPoint(p.lat,p.lng,false);});
 radiusMap.setView(point,15);
 setTimeout(()=>radiusMap.invalidateSize(),100);
}
function applyRadiusMapPoint(lat,lng,pan=true){
 const target=$('radiusMapTarget')?.value||'store';
 if(target==='area'){$('adminAreaLatitude').value=Number(lat).toFixed(7);$('adminAreaLongitude').value=Number(lng).toFixed(7);}
 else{$('adminStoreLatitude').value=Number(lat).toFixed(7);$('adminStoreLongitude').value=Number(lng).toFixed(7);}
 if(pan&&radiusMap)setRadiusMapPin(lat,lng);
}
function selectedRadiusStore(){return radiusStores.find(s=>s.store_id===$('radiusStoreChoice').value)||null;}
function renderRadiusSettings(){
 const select=$('radiusStoreChoice'),current=select.value;
 select.innerHTML='<option value="">Choose a restaurant</option>'+radiusStores.map(s=>'<option value="'+esc(s.store_id)+'">'+esc(s.store_name)+'</option>').join('');
 if(radiusStores.some(s=>s.store_id===current))select.value=current;
 updateRadiusStoreFields();
}
function updateRadiusStoreFields(){
 const store=selectedRadiusStore(),areas=$('radiusAreaChoice');
 if(!store){areas.innerHTML='<option value="">Choose a delivery area</option>';$('radiusConfigurationAudit').innerHTML='<p class="muted">Select a restaurant to view recorded changes.</p>';return;}
 loadRadiusConfigurationAudit();
 $('adminStoreLatitude').value=store.latitude??'';
 $('adminStoreLongitude').value=store.longitude??'';
 $('adminStoreRadius').value=store.radius_km??10;
 areas.innerHTML='<option value="">Choose a delivery area</option>'+(store.areas||[]).map(a=>'<option value="'+esc(a.area_id)+'">'+esc(a.area_name)+'</option>').join('');
 $('radiusSettingsSummary').innerHTML=(store.areas||[]).map(a=>'<div class="detail" style="margin-top:8px"><strong>'+esc(a.area_name)+'</strong>'+(a.distance_km==null?'Coordinates not configured':esc(a.distance_km)+' km from restaurant')+' · '+(a.eligible?'Within radius':a.excluded?'Excluded':a.coordinates_configured?'Outside radius':'Coordinates required')+(a.status?' · '+esc(nice(a.status)):'')+(a.exclusion_reason?'<br>Reason: '+esc(a.exclusion_reason):'')+'</div>').join('');
 if(store.latitude!=null&&store.longitude!=null)setRadiusMapPin(store.latitude,store.longitude);
}
function updateRadiusAreaFields(){
 const store=selectedRadiusStore(),area=store?.areas?.find(a=>a.area_id===$('radiusAreaChoice').value);
 $('adminAreaLatitude').value=area?.latitude??'';
 $('adminAreaLongitude').value=area?.longitude??'';
 $('excludeRadiusArea').checked=!!area?.excluded;
 $('radiusExclusionReason').value=area?.exclusion_reason||'';
 if(area?.latitude!=null&&area?.longitude!=null)setRadiusMapPin(area.latitude,area.longitude);
}
async function loadRadiusConfigurationAudit(){
 const store=selectedRadiusStore(),box=$('radiusConfigurationAudit');
 if(!store){box.innerHTML='<p class="muted">Select a restaurant to view recorded changes.</p>';return;}
 const {data,error}=await db.rpc('admin_list_store_delivery_area_configuration_events',{p_store_id:store.store_id});
 if(error){box.innerHTML='<p class="notice error">Could not load configuration history: '+esc(error.message)+'</p>';return;}
 const rows=Array.isArray(data)?data:[];
 box.innerHTML=rows.length?rows.map(e=>'<div class="detail" style="margin-top:8px"><strong>'+esc(nice(e.event_type))+' · '+esc(e.store_name||'Delivery-area catalogue')+'</strong>'+esc(e.area_name||'')+(e.reason?'<br>Reason: '+esc(e.reason):'')+'<br>'+esc(e.actor_role)+' · '+esc(new Date(e.created_at).toLocaleString('en-ZA'))+'</div>').join(''):'<p class="muted">No configuration changes have been recorded for this restaurant yet.</p>';
}
async function loadRadiusSettings(){
 note($('radiusSettingsMessage'),'Loading restaurant radius settings…');
 const {data,error}=await db.rpc('admin_list_store_delivery_radius_settings');
 if(error){note($('radiusSettingsMessage'),'Could not load radius settings: '+error.message,true);return;}
 radiusStores=Array.isArray(data)?data:[];
 renderRadiusSettings();
 if(window.L&&!radiusMap){
  radiusMap=L.map('adminDeliveryRadiusMap').setView([-29,24],5);
  L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',{maxZoom:19,attribution:'© OpenStreetMap contributors'}).addTo(radiusMap);
  radiusMap.on('click',e=>applyRadiusMapPoint(e.latlng.lat,e.latlng.lng));
  setTimeout(()=>radiusMap.invalidateSize(),100);
 }
 note($('radiusSettingsMessage'),radiusStores.length+' approved restaurant(s) loaded. Coordinates must be configured before new delivery-area requests can be approved.');
}
async function saveStoreRadiusSettings(){
 const store=selectedRadiusStore();if(!store){note($('radiusSettingsMessage'),'Choose a restaurant first.',true);return;}
 const lat=$('adminStoreLatitude').value===''?null:Number($('adminStoreLatitude').value),lng=$('adminStoreLongitude').value===''?null:Number($('adminStoreLongitude').value),radius=Number($('adminStoreRadius').value);
 if(lat===null||lng===null||!Number.isFinite(lat)||!Number.isFinite(lng)){note($('radiusSettingsMessage'),'Enter both restaurant coordinates.',true);return;}
 if(!Number.isInteger(radius)||radius<1||radius>100){note($('radiusSettingsMessage'),'Delivery radius must be between 1 km and 100 km.',true);return;}
 const loc=await db.rpc('admin_update_store_location',{p_store_id:store.store_id,p_latitude:lat,p_longitude:lng,p_reason:'Administrator updated restaurant map location.'});
 if(loc.error){note($('radiusSettingsMessage'),loc.error.message,true);return;}
 const rad=await db.rpc('admin_update_store_delivery_radius',{p_store_id:store.store_id,p_radius_km:radius});
 if(rad.error){note($('radiusSettingsMessage'),rad.error.message,true);return;}
 note($('radiusSettingsMessage'),'Restaurant coordinates and delivery radius saved.');
 await loadRadiusSettings();
}
async function saveRadiusAreaCentre(){
 const store=selectedRadiusStore(),areaId=$('radiusAreaChoice').value;
 if(!store||!areaId){note($('radiusSettingsMessage'),'Choose a restaurant and delivery area.',true);return;}
 const lat=Number($('adminAreaLatitude').value),lng=Number($('adminAreaLongitude').value);
 if(!Number.isFinite(lat)||!Number.isFinite(lng)){note($('radiusSettingsMessage'),'Enter both delivery-area centre coordinates.',true);return;}
 const {error}=await db.rpc('admin_update_delivery_area_centre',{p_delivery_area_fee_id:areaId,p_latitude:lat,p_longitude:lng});
 if(error){note($('radiusSettingsMessage'),error.message,true);return;}
 note($('radiusSettingsMessage'),'Delivery-area centre saved.');await loadRadiusSettings();$('radiusAreaChoice').value=areaId;updateRadiusAreaFields();
}
async function saveRadiusAreaExclusion(){
 const store=selectedRadiusStore(),areaId=$('radiusAreaChoice').value,excluded=$('excludeRadiusArea').checked,reason=$('radiusExclusionReason').value.trim();
 if(!store||!areaId){note($('radiusSettingsMessage'),'Choose a restaurant and delivery area.',true);return;}
 if(excluded&&reason.length<3){note($('radiusSettingsMessage'),'Enter a reason for excluding this area.',true);return;}
 const {error}=await db.rpc('admin_set_store_delivery_area_exclusion',{p_store_id:store.store_id,p_delivery_area_fee_id:areaId,p_excluded:excluded,p_reason:reason||null});
 if(error){note($('radiusSettingsMessage'),error.message,true);return;}
 note($('radiusSettingsMessage'),excluded?'Delivery area excluded for this restaurant.':'Delivery-area exclusion removed.');
 await loadRadiusSettings();$('radiusAreaChoice').value=areaId;updateRadiusAreaFields();
}

let merchantApplications=[],applicationFilter='all',applicationQuery='';
function applicationStatusLabel(status){return status==='submitted'?'New':nice(status);}
function renderApplicationStats(){
 const counts={all:merchantApplications.length,submitted:0,under_review:0,approved:0,rejected:0};
 merchantApplications.forEach(a=>{if(Object.prototype.hasOwnProperty.call(counts,a.application_status))counts[a.application_status]++;});
 $('applicationStats').innerHTML='<div class="review-stat"><span>Total applications</span><strong>'+counts.all+'</strong></div><div class="review-stat"><span>New applications</span><strong>'+counts.submitted+'</strong></div><div class="review-stat"><span>Under review</span><strong>'+counts.under_review+'</strong></div><div class="review-stat"><span>Approved</span><strong>'+counts.approved+'</strong></div>';
 $('applicationFilters').querySelectorAll('[data-application-filter]').forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.applicationFilter===applicationFilter)));
}
function renderApplications(){
 renderApplicationStats();
 const q=applicationQuery.trim().toLowerCase();
 const rows=merchantApplications.filter(a=>(applicationFilter==='all'||a.application_status===applicationFilter)&&(!q||[a.business_name,a.contact_person,a.contact_phone,a.contact_email,a.street_address,a.area,a.city,a.food_category,a.merchant_type].some(v=>String(v||'').toLowerCase().includes(q))));
 $('applicationResultCount').textContent='Showing '+rows.length+' of '+merchantApplications.length+' applications';
 $('applications').innerHTML=rows.length?rows.map(a=>{
  const submitted=a.submitted_at?new Date(a.submitted_at).toLocaleString('en-ZA'):'Date not supplied';
  const actions=a.application_status==='approved'?'<p class="muted">Store record created. It remains unpublished until its menu and store details are checked.</p>':a.application_status==='rejected'?'<p class="muted">This application has been rejected. Review its recorded notes below.</p>':'<div class="application-actions"><button class="primary" data-review="approved" data-id="'+esc(a.id)+'">Approve and create store</button><button class="secondary" data-review="under_review" data-id="'+esc(a.id)+'">Mark under review</button><button class="secondary danger" data-review="rejected" data-id="'+esc(a.id)+'">Reject application</button></div>';
  return '<article class="application"><div class="application-top"><div class="application-heading"><h3>'+esc(a.business_name||'Unnamed business')+'</h3><div class="application-subline"><span class="status application-status">'+esc(applicationStatusLabel(a.application_status))+'</span><span>Submitted '+esc(submitted)+'</span></div></div></div><div class="application-summary"><div class="detail"><strong>Contact person</strong>'+esc(a.contact_person||'Not supplied')+'</div><div class="detail"><strong>Phone</strong>'+esc(a.contact_phone||'Not supplied')+'</div><div class="detail"><strong>Business location</strong>'+esc([a.area,a.city].filter(Boolean).join(', ')||'Not supplied')+'</div></div>'+actions+'<details class="application-details"><summary>View full application details</summary><div class="grid"><div class="detail"><strong>Business type</strong>'+esc(nice(a.merchant_type))+'</div><div class="detail"><strong>Food category</strong>'+esc(nice(a.food_category))+'</div><div class="detail"><strong>Contact person</strong>'+esc(a.contact_person||'Not supplied')+'</div><div class="detail"><strong>Contact details</strong>'+esc(a.contact_phone||'Not supplied')+'<br>'+esc(a.contact_email||'Not supplied')+'</div><div class="detail"><strong>Full address</strong>'+esc([a.street_address,a.area,a.city].filter(Boolean).join(', ')||'Not supplied')+'</div><div class="detail"><strong>Registration</strong>'+esc(nice(a.registration_status))+(a.registration_number?': '+esc(a.registration_number):'')+'</div><div class="detail"><strong>Operating days</strong>'+esc((a.operating_days||[]).join(', ')||'Not supplied')+'</div><div class="detail"><strong>Operating hours</strong>'+esc(a.opening_time||'Not supplied')+' to '+esc(a.closing_time||'Not supplied')+'</div><div class="detail" style="grid-column:1/-1"><strong>Business description</strong>'+esc(a.business_description||'Not supplied')+'</div>'+(a.review_notes?'<div class="detail" style="grid-column:1/-1"><strong>Review notes</strong>'+esc(a.review_notes)+'</div>':'')+'</div></details></article>';
 }).join(''):'<div class="review-empty">'+(merchantApplications.length?'No applications match the selected filter or search.':'No merchant applications have been submitted yet.')+'</div>';
}
async function loadApplications(){
 note($('workspaceMessage'),'Loading applications…');
 const {data,error}=await db.from('merchant_applications').select('*').order('submitted_at',{ascending:false});
 if(error){note($('workspaceMessage'),'Could not load applications: '+error.message,true);return;}
 merchantApplications=Array.isArray(data)?data:[];
 note($('workspaceMessage'),merchantApplications.length+' application(s) loaded.');
 renderApplications();
}
async function review(id,decision){
let reviewNotes='';
if(decision==='rejected'||decision==='under_review'){reviewNotes=prompt(decision==='rejected'?'Enter a reason for rejection:':'Optional review note:')??null;if(reviewNotes===null)return;}
if(decision==='approved'&&!confirm('Approve this merchant and create an unpublished store?'))return;
const {error}=await db.rpc('review_merchant_application',{p_application_id:id,p_decision:decision,p_review_notes:reviewNotes});
if(error){note($('workspaceMessage'),'Review failed: '+error.message,true);return;}
note($('workspaceMessage'),'Application updated: '+nice(decision)+'.');
await loadApplications();
}
$('loginForm').addEventListener('submit',async e=>{e.preventDefault();const b=e.currentTarget.querySelector('button');b.disabled=true;const {data,error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});if(error)note(authMessage,error.message,true);else await checkAdmin(data.session);b.disabled=false;});
$('refresh').addEventListener('click',async()=>{await loadApplications();await Promise.all([loadDeliveryAreaRequests(),loadDeliveryAreaNotifications(),loadRadiusSettings()]);});
$('refreshDeliveryAreas').addEventListener('click',loadDeliveryAreaRequests);
$('radiusStoreChoice').addEventListener('change',updateRadiusStoreFields);
$('radiusAreaChoice').addEventListener('change',updateRadiusAreaFields);
$('saveStoreRadiusSettings').addEventListener('click',saveStoreRadiusSettings);
$('saveAreaCentre').addEventListener('click',saveRadiusAreaCentre);
$('saveAreaExclusion').addEventListener('click',saveRadiusAreaExclusion);$('refreshDeliveryAreaNotifications').addEventListener('click',loadDeliveryAreaNotifications);
$('deliveryAreaRequests').addEventListener('click',e=>{const b=e.target.closest('[data-area-decision]');if(b)reviewDeliveryArea(b);});
$('deliveryAreaNotifications').addEventListener('click',async e=>{const b=e.target.closest('[data-read-area-notification]');if(!b)return;b.disabled=true;const {error}=await db.rpc('admin_mark_delivery_area_notification_read',{p_notification_id:b.dataset.readAreaNotification});if(error){note($('deliveryAreaReviewMessage'),'Could not mark notification as read: '+error.message,true);b.disabled=false;return;}await loadDeliveryAreaNotifications();});
$('logout').addEventListener('click',async()=>{await db.auth.signOut();location.reload();});
$('applications').addEventListener('click',e=>{const b=e.target.closest('[data-review]');if(b)review(b.dataset.id,b.dataset.review);});
$('applicationSearch').addEventListener('input',e=>{applicationQuery=e.target.value;renderApplications();});
$('applicationFilters').addEventListener('click',e=>{const b=e.target.closest('[data-application-filter]');if(!b)return;applicationFilter=b.dataset.applicationFilter;renderApplications();});

if(!db){note(authMessage,'Supabase did not initialise. Check the client configuration.',true);return;}
db.auth.getSession().then(({data,error})=>{if(error)note(authMessage,error.message,true);else checkAdmin(data.session);});
db.auth.onAuthStateChange((_event,session)=>setTimeout(()=>checkAdmin(session),0));
})();