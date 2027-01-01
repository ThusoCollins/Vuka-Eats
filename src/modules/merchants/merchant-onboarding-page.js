import { createMerchantService } from './merchant-service.js';

(function(){
const db=window.vukaSupabase;
const merchantService=db?createMerchantService(db):null;
const $=id=>document.getElementById(id);
const authMessage=$('authMessage'),applicationArea=$('applicationArea'),authArea=$('authArea');
function message(node,text,error){node.textContent=text;node.className='message show'+(error?' error':'');}
function setTab(tab){const signup=tab==='signup';$('loginForm').hidden=signup;$('signupForm').hidden=!signup;$('loginTab').classList.toggle('active',!signup);$('signupTab').classList.toggle('active',signup);}
$('loginTab').addEventListener('click',()=>setTab('login'));
$('signupTab').addEventListener('click',()=>setTab('signup'));
$('registrationStatus').addEventListener('change',e=>{$('registrationNumberField').hidden=e.target.value!=='registered';$('registrationNumber').required=e.target.value==='registered';});
async function loadApplication(user){
$('signOut').hidden=false;
authArea.hidden=true;
applicationArea.hidden=false;
$('authMessage').hidden=true;
$('applicationForm').hidden=true;
$('existingApplication').hidden=true;
let accountAvailable;
try{accountAvailable=await merchantService.isAccountTypeAvailable();}catch{
message($('applicationMessage'),'We could not verify this account type. Please try again later.',true);
return;
}
if(accountAvailable !== true){
message($('existingApplication'),'This account is reserved for driver registration and cannot be used to apply as a merchant. Use a different account for merchant registration.',true);
$('signOut').textContent='Go back to signing in';
$('signOut').hidden=false;
$('existingApplication').hidden=false;
return;
}
let merchantRows;
try{merchantRows=await merchantService.getMerchantApplications(user.id);}catch(error){message($('applicationMessage'),'Could not verify your merchant account: '+error.message,true);return;}
const approvedMerchants=(merchantRows||[]).filter(m=>m.verification_status==='approved');
let ownedStoreCount=0;
if(merchantRows&&merchantRows.length){
try{ownedStoreCount=await merchantService.getOwnedStoreCount(merchantRows.map(m=>m.id));}catch(error){message($('applicationMessage'),'Could not check your current store limit: '+error.message,true);return;}
if(ownedStoreCount>=3){
$('applicationForm').hidden=true;
message($('existingApplication'),'Your merchant account already has three stores, which is the maximum allowed. You can manage your existing stores from the merchant dashboard.');
const dashboardLink=document.createElement('a');dashboardLink.href='merchant.html';dashboardLink.textContent='Open merchant dashboard';dashboardLink.className='primary';dashboardLink.style.display='inline-block';dashboardLink.style.marginTop='12px';$('existingApplication').appendChild(dashboardLink);
$('existingApplication').hidden=false;
return;
}
}
let app;
try{app=await merchantService.getPendingMerchantApplication(user.id);}catch(error){message($('applicationMessage'),'Could not load your application: '+error.message,true);return;}
if(app){
$('applicationForm').hidden=true;
const labels={pending:'Received',under_review:'Under review'};
message($('existingApplication'),'Application for '+app.business_name+'. Status: '+(labels[app.application_status]||app.application_status)+'. '+(app.review_notes||''),false);
$('existingApplication').hidden=false;
}else{
$('applicationForm').hidden=false;
$('existingApplication').hidden=true;
if(approvedMerchants.length){
message($('applicationMessage'),'You currently manage '+ownedStoreCount+' of 3 permitted stores. You may apply for another business using a different business name. The new store will be added to your existing merchant account after approval.',false);
}else{
$('applicationMessage').hidden=true;
}
}
}
async function updateSession(session){
if(session){await loadApplication(session.user);}
else{applicationArea.hidden=true;authArea.hidden=false;$('authMessage').hidden=false;message(authMessage,'Sign in or create an account to start your application.');}
}
if(!db){message(authMessage,'Supabase did not initialise. Reload the page and check the connection.',true);return;}
$('signupForm').addEventListener('submit',async e=>{
e.preventDefault();const button=e.currentTarget.querySelector('button[type=submit]');button.disabled=true;
try{
const {data,error}=await db.auth.signUp({email:$('signupEmail').value.trim(),password:$('signupPassword').value,options:{data:{full_name:$('signupName').value.trim(),phone:$('signupPhone').value.trim()}}});
if(error)throw error;
if(data.session){message(authMessage,'Account created.');await updateSession(data.session);}
else message(authMessage,'Account created. Check your email for the confirmation link. Once confirmed, return here and sign in.');
}catch(err){message(authMessage,err.message,true);}finally{button.disabled=false;}
});
$('loginForm').addEventListener('submit',async e=>{
e.preventDefault();const button=e.currentTarget.querySelector('button[type=submit]');button.disabled=true;
try{const {data,error}=await db.auth.signInWithPassword({email:$('loginEmail').value.trim(),password:$('loginPassword').value});if(error)throw error;await updateSession(data.session);}
catch(err){message(authMessage,err.message,true);}finally{button.disabled=false;}
});
$('applicationForm').addEventListener('submit',async e=>{
e.preventDefault();const form=e.currentTarget,button=$('submitApplication');button.disabled=true;
try{
const {data:userData,error:userError}=await db.auth.getUser();if(userError)throw userError;if(!userData.user)throw new Error('Sign in before submitting your application.');
const fd=new FormData(form),days=fd.getAll('operating_days');
const payload={user_id:userData.user.id,business_name:String(fd.get('business_name')).trim(),merchant_type:fd.get('merchant_type'),food_category:fd.get('food_category'),contact_person:String(fd.get('contact_person')).trim(),contact_phone:String(fd.get('contact_phone')).trim(),contact_email:String(fd.get('contact_email')).trim(),street_address:String(fd.get('street_address')).trim(),area:String(fd.get('area')).trim(),city:String(fd.get('city')).trim(),business_description:String(fd.get('business_description')||'').trim()||null,registration_status:fd.get('registration_status'),registration_number:String(fd.get('registration_number')||'').trim()||null,operating_days:days,opening_time:fd.get('opening_time')||null,closing_time:fd.get('closing_time')||null};
await merchantService.submitMerchantApplication(payload);
form.reset();message($('applicationMessage'),'Your merchant application has been submitted. It is now awaiting review. Your store will not be visible to customers until it has been approved and published.');form.hidden=true;
}catch(err){message($('applicationMessage'),err.message,true);}finally{button.disabled=false;}
});
$('signOut').addEventListener('click',async()=>{const {error}=await db.auth.signOut();if(error){message(authMessage,error.message,true);return;}setTab('login');await updateSession(null);});
db.auth.onAuthStateChange((_event,session)=>{setTimeout(()=>updateSession(session),0);});
db.auth.getSession().then(({data,error})=>{if(error)message(authMessage,error.message,true);else updateSession(data.session);});
})();