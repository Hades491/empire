(function(){
  const script=document.currentScript;
  const projectId=script&&script.dataset.empireProject;
  const productKey=script&&script.dataset.empireKey;
  if(!projectId||!productKey){
    console.warn('EMPIRE tracking needs data-empire-project and data-empire-key. Create a key in Product API & keys.');
    return;
  }
  const endpoint='https://mvriklubjerxykzpgcyn.supabase.co/functions/v1/product-events';
  const publishableKey='sb_publishable_eRXhs6aSPHt7iQqJDyt4Mw_YzT15BYO';
  let visitor;
  try{
    visitor=localStorage.getItem('empire_visitor_id');
    if(!visitor){visitor=crypto.randomUUID();localStorage.setItem('empire_visitor_id',visitor)}
  }catch(e){visitor=crypto.randomUUID()}
  function track(eventName){
    if(typeof eventName!=='string'||!/^[A-Za-z0-9_.:-]{1,80}$/.test(eventName))return;
    const payload={visitor_id:visitor,event_name:eventName,page_path:location.pathname.slice(0,500)};
    fetch(endpoint,{
      method:'POST',
      headers:{apikey:publishableKey,'x-empire-key':productKey,'Content-Type':'application/json'},
      body:JSON.stringify(payload),
      keepalive:true,
      mode:'cors'
    }).catch(function(){});
  }
  window.empireTrack=track;
  track('page_view');
})();