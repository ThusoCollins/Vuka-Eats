(function(){
const db=window.vukaSupabase;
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
const {data:accountAvailable,error:eligibilityError}=await db.rpc('account_type_available',{p_requested_type:'merchant'});
if(eligibilityError || accountAvailable !== true){
if(eligibilityError){
message($('applicationMessage'),'We could not verify this account type. Please try again later.',true);
return;
}
message($('existingApplication'),'This account is reserved for driver registration and cannot be used to apply as a merchant. Use a different account for merchant registration.',true);
$('signOut').textContent='Go back to signing in';
$('signOut').hidden=false;
$('existingApplication').hidden=false;
return;
}
const {data:merchantRows,error:merchantError}=await db.from('merchants').select('id,verification_status').eq('owner_user_id',user.id);
if(merchantError){message($('applicationMessage'),'Could not verify your merchant account: '+merchantError.message,true);return;}
const approvedMerchants=(merchantRows||[]).filter(m=>m.verification_status==='approved');
let ownedStoreCount=0;
if(merchantRows&&merchantRows.length){
const {count,error:storeCountError}=await db.from('stores').select('id',{count:'exact',head:true}).in('merchant_id',merchantRows.map(m=>m.id));
if(storeCountError){message($('applicationMessage'),'Could not check your current store limit: '+storeCountError.message,true);return;}
ownedStoreCount=count||0;
if(ownedStoreCount>=3){
$('applicationForm').hidden=true;
message($('existingApplication'),'Your merchant account already has three stores, which is the maximum allowed. You can manage your existing stores from the merchant dashboard.');
const dashboardLink=document.createElement('a');dashboardLink.href='merchant.html';dashboardLink.textContent='Open merchant dashboard';dashboardLink.className='primary';dashboardLink.style.display='inline-block';dashboardLink.style.marginTop='12px';$('existingApplication').appendChild(dashboardLink);
$('existingApplication').hidden=false;
return;
}
}
const {data,error}=await db.from('merchant_applications').select('id,business_name,application_status,review_notes,submitted_at,merchant_id,store_id').eq('user_id',user.id).in('application_status',['pending','under_review']).order('submitted_at',{ascending:false}).limit(1);
if(error){message($('applicationMessage'),'Could not load your application: '+error.message,true);return;}
const app=data&&data[0];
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
const {error}=await db.from('merchant_applications').insert(payload);if(error)throw error;
form.reset();message($('applicationMessage'),'Your merchant application has been submitted. It is now awaiting review. Your store will not be visible to customers until it has been approved and published.');form.hidden=true;
}catch(err){message($('applicationMessage'),err.message,true);}finally{button.disabled=false;}
});
$('signOut').addEventListener('click',async()=>{const {error}=await db.auth.signOut();if(error){message(authMessage,error.message,true);return;}setTab('login');await updateSession(null);});
db.auth.onAuthStateChange((_event,session)=>{setTimeout(()=>updateSession(session),0);});
db.auth.getSession().then(({data,error})=>{if(error)message(authMessage,error.message,true);else updateSession(data.session);});
})();