import { createAdminOperationsService } from './admin-operations-service.js';

(function(){
const adminOperationsService=createAdminOperationsService(window.vukaSupabase);
const db=window.vukaSupabase,$=id=>document.getElementById(id);
const authPanel=$('authPanel'),workspace=$('workspace'),authMessage=$('authMessage');
function note(node,text,error=false){node.textContent=text;node.className='notice'+(error?' error':'');}
function esc(v){return String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function nice(v){return String(v||'').replaceAll('_',' ').replace(/\b\w/g,c=>c.toUpperCase());}
async function checkAdmin(session){
 if(!session){authPanel.hidden=false;workspace.hidden=true;return;}
 const access=await window.vukaAdminAccess(session);
 if(!access.authorized){authPanel.hidden=false;workspace.hidden=true;note(authMessage,access.reason==='verification_error'?'Could not verify administrator access: '+access.error.message:access.reason==='not_admin'?'This account does not have administrator access.':'Your administrator session has expired. Please sign in again.',true);return;}
 const data=access.profile;
 authPanel.hidden=true;workspace.hidden=false;$('adminIdentity').textContent='Signed in as '+(data.full_name||session.user.email)+' (administrator)';await loadApplications();
}
async function loadApplications(){
 note($('workspaceMessage'),'Loading driver applications...');
 const {data,error}=await adminOperationsService.listDriverApplications();
 if(error){note($('workspaceMessage'),'Could not load driver applications: '+error.message,true);return;}
 const ids=data.map(a=>a.user_id);
 let users=[];
 if(ids.length){const result=await adminOperationsService.listDriverApplicantUsers(ids);if(result.error){note($('workspaceMessage'),'Could not load applicant details: '+result.error.message,true);return;}users=result.data||[];}
 const byId=new Map(users.map(u=>[u.id,u]));
 note($('workspaceMessage'),data.length+' driver application(s) found.');
 $('applications').innerHTML=data.length?data.map(a=>{
  const u=byId.get(a.user_id)||{};
  const canReview=['pending','under_review'].includes(a.application_status);
  return '<article class="application"><div style="display:flex;justify-content:space-between;gap:12px;align-items:start;flex-wrap:wrap"><div><h2 style="margin:0 0 6px">'+esc(u.full_name||'Applicant')+'</h2><span class="status">'+esc(nice(a.application_status))+'</span></div><span class="muted">Submitted: '+(a.submitted_at?new Date(a.submitted_at).toLocaleString('en-ZA'):'')+'</span></div><div class="grid"><div class="detail"><strong>Contact details</strong>'+esc(u.email||'')+'<br>'+esc(u.phone||'')+'</div><div class="detail"><strong>Residential / service area</strong>'+esc(a.residential_area)+'</div><div class="detail"><strong>Vehicle</strong>'+esc(nice(a.vehicle_type))+'</div><div class="detail"><strong>Registration</strong>'+esc(a.registration_plate)+'</div><div class="detail"><strong>Valid driver licence</strong>'+((a.has_valid_drivers_licence)?'Yes':'No')+'</div><div class="detail"><strong>Availability and notes</strong>'+esc(a.availability_notes||'Not supplied')+'</div>'+(a.review_notes?'<div class="detail" style="grid-column:1/-1"><strong>Review notes</strong>'+esc(a.review_notes)+'</div>':'')+'</div>'+(canReview?'<div class="actions"><button class="primary" data-review="approved" data-id="'+a.id+'">Approve driver</button><button class="secondary" data-review="under_review" data-id="'+a.id+'">Mark under review</button><button class="secondary danger" data-review="rejected" data-id="'+a.id+'">Reject application</button></div>':(a.application_status==='approved'?'<p class="muted">This driver account is approved and can sign in to the driver workspace.</p>':''))+'</article>';
 }).join(''):'<div class="panel">No driver applications have been submitted yet.</div>';
}
async function review(id,decision){
 let notes=null;
 if(decision!=='approved'){notes=prompt(decision==='rejected'?'Enter a reason for rejection:':'Optional review note:');if(notes===null)return;}
 if(decision==='approved'&&!confirm('Approve this driver? This activates the account and allows it to accept deliveries.'))return;
 const {error}=await adminOperationsService.reviewDriverApplication(id,decision,notes);
 if(error){note($('workspaceMessage'),'Review failed: '+error.message,true);return;}
 note($('workspaceMessage'),'Driver application updated: '+nice(decision)+'.');await loadApplications();
}
$('loginForm').addEventListener('submit',async e=>{e.preventDefault();const b=e.currentTarget.querySelector('button');b.disabled=true;const {data,error}=await db.auth.signInWithPassword({email:$('email').value.trim(),password:$('password').value});if(error)note(authMessage,error.message,true);else await checkAdmin(data.session);b.disabled=false;});
$('refresh').addEventListener('click',loadApplications);
$('logout').addEventListener('click',async()=>{await db.auth.signOut();location.reload();});
$('applications').addEventListener('click',e=>{const b=e.target.closest('[data-review]');if(b)review(b.dataset.id,b.dataset.review);});
if(!db){note(authMessage,'Supabase did not initialise. Check the client configuration.',true);return;}
db.auth.getSession().then(({data,error})=>{if(error){authPanel.hidden=false;note(authMessage,error.message,true);}else checkAdmin(data.session);});
db.auth.onAuthStateChange((_event,session)=>setTimeout(()=>checkAdmin(session),0));
})();