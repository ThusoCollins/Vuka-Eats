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
authPanel.hidden=true;workspace.hidden=false;$('adminIdentity').textContent='Signed in as '+(data.full_name||session.user.email)+' (administrator)';await loadApplications();
}
async function loadApplications(){
note($('workspaceMessage'),'Loading applications...');
const {data,error}=await db.from('merchant_applications').select('*').order('submitted_at',{ascending:false});
if(error){note($('workspaceMessage'),'Could not load applications: '+error.message,true);return;}
note($('workspaceMessage'),data.length+' application(s) found.');
$('applications').innerHTML=data.length?data.map(a=>`<article class="application"><div style="display:flex;justify-content:space-between;gap:12px;align-items:start;flex-wrap:wrap"><div><h2 style="margin:0 0 6px">${esc(a.business_name)}</h2><span class="status">${esc(nice(a.application_status))}</span></div><span class="muted">Submitted: ${new Date(a.submitted_at).toLocaleString('en-ZA')}</span></div><div class="grid">
<div class="detail"><strong>Business type</strong>${esc(nice(a.merchant_type))}</div><div class="detail"><strong>Food category</strong>${esc(nice(a.food_category))}</div>
<div class="detail"><strong>Contact person</strong>${esc(a.contact_person)}</div><div class="detail"><strong>Contact details</strong>${esc(a.contact_phone)}<br>${esc(a.contact_email)}</div>
<div class="detail"><strong>Location</strong>${esc(a.street_address)}, ${esc(a.area)}, ${esc(a.city)}</div><div class="detail"><strong>Registration</strong>${esc(nice(a.registration_status))}${a.registration_number?': '+esc(a.registration_number):''}</div>
<div class="detail"><strong>Operating days</strong>${esc((a.operating_days||[]).join(', ')||'Not supplied')}</div><div class="detail"><strong>Hours</strong>${esc(a.opening_time||'Not supplied')} to ${esc(a.closing_time||'Not supplied')}</div>
<div class="detail" style="grid-column:1/-1"><strong>Business description</strong>${esc(a.business_description||'Not supplied')}</div>
${a.review_notes?`<div class="detail" style="grid-column:1/-1"><strong>Previous review notes</strong>${esc(a.review_notes)}</div>`:''}
</div>${a.application_status==='approved'?'<p class="muted">Store record created. It remains unpublished until its menu and store details are checked.</p>':`<div class="actions"><button class="primary" data-review="approved" data-id="${a.id}">Approve and create store</button><button class="secondary" data-review="under_review" data-id="${a.id}">Mark under review</button><button class="secondary danger" data-review="rejected" data-id="${a.id}">Reject application</button></div>`}</article>`).join(''):'<div class="panel">No merchant applications have been submitted yet.</div>';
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
$('refresh').addEventListener('click',loadApplications);
$('logout').addEventListener('click',async()=>{await db.auth.signOut();location.reload();});
$('applications').addEventListener('click',e=>{const b=e.target.closest('[data-review]');if(b)review(b.dataset.id,b.dataset.review);});
if(!db){note(authMessage,'Supabase did not initialise. Check the client configuration.',true);return;}
db.auth.getSession().then(({data,error})=>{if(error)note(authMessage,error.message,true);else checkAdmin(data.session);});
db.auth.onAuthStateChange((_event,session)=>setTimeout(()=>checkAdmin(session),0));
})();