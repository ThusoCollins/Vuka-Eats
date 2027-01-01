import { createAdminOperationsService } from './admin-operations-service.js';

(function(){
const adminOperationsService=createAdminOperationsService(window.vukaSupabase);
const db=window.vukaSupabase,$=id=>document.getElementById(id);
const authPanel=$('authPanel'),workspace=$('workspace'),authMessage=$('authMessage');
function note(node,text,error){node.textContent=text;node.className='notice'+(error?' error':'');}
function esc(value){return String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function nice(value){return String(value||'').replaceAll('_',' ').replace(/\b\w/g,c=>c.toUpperCase());}
function money(cents){return 'R'+(Number(cents||0)/100).toFixed(2);}
async function checkAdmin(session){
 if(!session){authPanel.hidden=false;workspace.hidden=true;return;}
 const access=await window.vukaAdminAccess(session);
 if(!access.authorized){authPanel.hidden=false;workspace.hidden=true;note(authMessage,access.reason==='verification_error'?'Could not verify administrator access: '+access.error.message:access.reason==='not_admin'?'This account does not have administrator access.':'Your administrator session has expired. Please sign in again.',true);return;}
 const data=access.profile;
 authPanel.hidden=true;workspace.hidden=false;$('adminIdentity').textContent='Signed in as '+(data.full_name||session.user.email)+' (administrator)';await loadStores();
}
async function loadStores(){
 note($('workspaceMessage'),'Loading stores for review...');
 const {data,error}=await adminOperationsService.listStoresForReview();
 if(error){note($('workspaceMessage'),'Could not load stores: '+error.message,true);return;}
 const stores=data||[];
 note($('workspaceMessage'),stores.length+' store(s) found.');
 $('stores').innerHTML=stores.length?stores.map(s=>{
  const items=Array.isArray(s.products)?s.products:[];
  const hours=Array.isArray(s.store_hours)?s.store_hours:[];
  return '<article class="store-card"><div style="display:flex;justify-content:space-between;gap:12px;align-items:start;flex-wrap:wrap"><div><h2 style="margin:0 0 6px">'+esc(s.store_name)+'</h2><span class="status">'+esc(nice(s.publication_review_status))+'</span> '+(s.is_published?'<span class="status">Published</span>':'<span class="status">Unpublished</span>')+'</div><span class="muted">'+(s.is_open?'Currently open':'Currently closed')+'</span></div>'+
  '<div class="grid"><div class="detail"><strong>Merchant</strong>'+esc(s.merchant_name)+'</div><div class="detail"><strong>Contact person</strong>'+esc(s.merchant_contact_person)+'</div><div class="detail"><strong>Contact details</strong>'+esc(s.store_phone)+'<br>'+esc(s.merchant_contact_email)+'</div><div class="detail"><strong>Delivery area</strong>'+esc(s.delivery_area||'Not supplied')+'</div><div class="detail"><strong>Business category</strong>'+esc(nice(s.store_category))+'</div><div class="detail"><strong>Address</strong>'+esc(s.store_address)+'</div><div class="detail" style="grid-column:1/-1"><strong>Store description</strong>'+esc(s.store_description||'Not supplied')+'</div><div class="detail"><strong>Operating hours</strong>'+esc(hours.length?hours.map(h=>['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'][h.weekday]+': '+(h.is_closed?'Closed':String(h.opens_at||'').slice(0,5)+' to '+String(h.closes_at||'').slice(0,5))).join(' | '):'No hours supplied')+'</div><div class="detail"><strong>Menu items</strong>'+items.length+' item(s)</div></div>'+
  '<h3 style="margin:20px 0 0;font-size:16px">Menu review</h3>'+(items.length?'<div class="menu">'+items.map(p=>'<article class="item">'+(p.image_url?'<img src="'+esc(p.image_url)+'" alt="'+esc(p.name)+'">':'<div class="no-image">No image</div>')+'<div class="item-info"><strong>'+esc(p.name)+'</strong><p>'+esc(p.category||'Uncategorised')+' · '+(p.is_available?'Available':'Unavailable')+(p.stock_quantity===null?'':' · '+p.stock_quantity+' in stock')+'</p><p>'+esc(p.description||'No description supplied')+'</p><span class="price">'+money(p.price_cents)+'</span></div></article>').join('')+'</div>':'<div class="notice error">No menu items have been added.</div>')+
  (s.publication_review_notes?'<div class="notice"><strong>Previous review note:</strong> '+esc(s.publication_review_notes)+'</div>':'')+
  '<div class="actions">'+(s.is_published?'<button class="secondary danger" data-decision="unpublished" data-id="'+s.store_id+'">Unpublish store</button>':'<button class="primary" data-decision="approved" data-id="'+s.store_id+'">Approve and publish store</button>')+'<button class="secondary" data-decision="changes_requested" data-id="'+s.store_id+'">Request changes</button></div></article>';
 }).join(''):'<div class="panel">No stores have been created yet.</div>';
}
async function reviewStore(id,decision){
 let notes='';
 if(decision==='changes_requested'||decision==='unpublished'){notes=prompt(decision==='changes_requested'?'Describe the changes the merchant must make:':'Optional reason for unpublishing:');if(notes===null)return;if(decision==='changes_requested'&&!notes.trim()){note($('workspaceMessage'),'Enter the changes required before submitting this decision.',true);return;}}
 const promptText=decision==='approved'?'Publish this store? Customers will be able to see its listing, but the store will remain closed until the merchant opens it.':decision==='unpublished'?'Unpublish this store?':'Send this store back for changes?';
 if(!confirm(promptText))return;
 const {error}=await adminOperationsService.reviewStore(id,decision,notes);
 if(error){note($('workspaceMessage'),'Store review failed: '+error.message,true);return;}
 note($('workspaceMessage'),decision==='approved'?'Store approved and published.':decision==='unpublished'?'Store unpublished.':'Changes requested from merchant.');
 await loadStores();
}
$('loginForm').addEventListener('submit',async e=>{e.preventDefault();const b=e.currentTarget.querySelector('button');b.disabled=true;const {data,error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});if(error)note(authMessage,error.message,true);else await checkAdmin(data.session);b.disabled=false;});
$('refresh').addEventListener('click',loadStores);
$('logout').addEventListener('click',async()=>{await db.auth.signOut();location.reload();});
$('stores').addEventListener('click',e=>{const b=e.target.closest('[data-decision]');if(b)reviewStore(b.dataset.id,b.dataset.decision);});
if(!db){note(authMessage,'Supabase did not initialise. Check the client configuration.',true);return;}
db.auth.getSession().then(({data,error})=>{if(error){authPanel.hidden=false;note(authMessage,error.message,true);}else checkAdmin(data.session);});
db.auth.onAuthStateChange((_event,session)=>setTimeout(()=>checkAdmin(session),0));
})();