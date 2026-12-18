const seedAssignments = [
  {id:'LM-2048',merchant:'Thavha Kitchen',merchantAddress:'Malamulele Road, Thohoyandou',customer:'Customer A',customerAddress:'Block F, Thohoyandou',items:'2 meal items',fee:32, distance:'3.2 km',status:'Available'},
  {id:'LM-2051',merchant:'Thohoyandou Fresh Market',merchantAddress:'Main Road, Thohoyandou',customer:'Customer B',customerAddress:'Makwarela, Thohoyandou',items:'1 grocery order',fee:38,distance:'4.8 km',status:'Available'},
  {id:'LM-2039',merchant:'Venda Bakery',merchantAddress:'Town Centre, Thohoyandou',customer:'Customer C',customerAddress:'P East, Thohoyandou',items:'1 bakery order',fee:29,distance:'2.1 km',status:'Delivered',note:'Handed to customer'}
];
const stateKey='localMarketDriverDemoV1';
let state=loadState();
let proofOrderId=null;
const $=id=>document.getElementById(id);
function loadState(){try{const saved=JSON.parse(localStorage.getItem(stateKey));return saved||{online:false,assignments:seedAssignments,profile:{name:'Demo Driver',vehicle:'Motorcycle',registration:'Demo vehicle'}}}catch{return{online:false,assignments:seedAssignments,profile:{name:'Demo Driver',vehicle:'Motorcycle',registration:'Demo vehicle'}}}}
function save(){localStorage.setItem(stateKey,JSON.stringify(state));}
function money(value){return 'R '+Number(value).toFixed(2)}
function toast(message){const el=$('toast');el.textContent=message;el.classList.add('show');clearTimeout(toast.timer);toast.timer=setTimeout(()=>el.classList.remove('show'),2400)}
function progressLabel(status){return ({Accepted:'Accepted',Collected:'Collected', 'On the way':'On the way',Delivered:'Delivered'})[status]||status}
function nextAction(order){if(order.status==='Accepted')return ['Mark collected','Collected'];if(order.status==='Collected')return ['Start delivery','On the way'];if(order.status==='On the way')return ['Confirm delivery','Proof'];return null}
function render(){
  $('availabilityToggle').checked=state.online;
  $('availabilityLabel').textContent=state.online?'Currently online':'Currently offline';
  $('availabilityLabel').className='status-dot '+(state.online?'online':'offline');
  $('driverName').value=state.profile.name;$('vehicleType').value=state.profile.vehicle;$('vehicleRegistration').value=state.profile.registration;
  $('vehicleDisplay').textContent=state.profile.vehicle;$('registrationDisplay').textContent=state.profile.registration||'Not provided';
  const completed=state.assignments.filter(x=>x.status==='Delivered');const active=state.assignments.filter(x=>['Accepted','Collected','On the way'].includes(x.status));
  $('deliveriesToday').textContent=completed.length;$('earningsToday').textContent=money(completed.reduce((sum,x)=>sum+x.fee,0));$('activeCount').textContent=active.length;
  const available=state.assignments.filter(x=>x.status==='Available');$('queueCount').textContent=available.length+' new';
  const list=$('assignmentList');list.innerHTML='';
  const visible=state.assignments.filter(x=>x.status!=='Delivered');
  if(!visible.length){list.innerHTML='<div class="empty-state">No active assignments. New jobs will appear here when available.</div>'}
  visible.forEach(order=>{
    const card=document.createElement('article');card.className='assignment-card';
    const actions=order.status==='Available'?`<button class="primary-button" data-action="accept" data-id="${order.id}" ${!state.online?'disabled':''}>Accept delivery</button><button class="outline-button" data-action="decline" data-id="${order.id}">Decline</button>`:(()=>{const next=nextAction(order);return next?`<button class="primary-button" data-action="${next[1]==='Proof'?'proof':'progress'}" data-next="${next[1]}" data-id="${order.id}">${next[0]}</button>`:''})();
    card.innerHTML=`<div class="assignment-top"><div><div class="order-id">ORDER ${order.id}</div><strong>${order.items}</strong></div><div class="order-price">${money(order.fee)} fee</div></div><div class="route"><div class="route-rail"><i></i><b></b><i></i></div><div class="route-details"><strong>Pickup: ${order.merchant}</strong><span>${order.merchantAddress}</span><div style="height:13px"></div><strong>Drop-off: ${order.customer}</strong><span>${order.customerAddress}</span></div></div><div class="assignment-meta"><span class="meta-chip">${order.distance}</span><span class="meta-chip">${progressLabel(order.status)}</span></div><div class="card-actions">${actions}</div>`;
    list.appendChild(card);
  });
  const history=$('historyList');history.innerHTML='';const done=state.assignments.filter(x=>x.status==='Delivered').slice().reverse();
  if(!done.length){history.innerHTML='<div class="empty-state">Completed deliveries will appear here.</div>'}else done.forEach(order=>{const row=document.createElement('div');row.className='history-item';row.innerHTML=`<div><strong>${order.id} · ${order.merchant}</strong><span>${order.customerAddress} · ${order.note||'Delivery confirmed'}</span></div><span class="history-amount">${money(order.fee)}</span>`;history.appendChild(row)});
}
$('availabilityToggle').addEventListener('change',event=>{state.online=event.target.checked;save();render();toast(state.online?'You are now available for assignments.':'You are now offline.')});
$('assignmentList').addEventListener('click',event=>{const button=event.target.closest('button[data-action]');if(!button)return;const order=state.assignments.find(x=>x.id===button.dataset.id);if(!order)return;const action=button.dataset.action;if(action==='accept'){if(!state.online){toast('Go online before accepting an assignment.');return}order.status='Accepted';toast('Assignment accepted.')}else if(action==='decline'){order.status='Declined';toast('Assignment declined.')}else if(action==='progress'){order.status=button.dataset.next;toast('Order status updated.')}else if(action==='proof'){proofOrderId=order.id;$('proofNote').value='';$('proofDialog').showModal();return}save();render()});
$('editProfileButton').addEventListener('click',()=>$('profileDialog').showModal());
$('profileForm').addEventListener('submit',event=>{if(event.submitter?.value==='cancel')return;event.preventDefault();state.profile={name:$('driverName').value.trim(),vehicle:$('vehicleType').value,registration:$('vehicleRegistration').value.trim()};save();$('profileDialog').close();render();toast('Driver profile saved on this device.')});
$('proofForm').addEventListener('submit',event=>{if(event.submitter?.value==='cancel')return;event.preventDefault();const order=state.assignments.find(x=>x.id===proofOrderId);if(!order)return;order.status='Delivered';order.note=$('proofNote').value.trim();order.completedAt=new Date().toISOString();save();$('proofDialog').close();render();toast('Delivery marked as completed.')});
render();
