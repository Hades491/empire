(function(){
  const script=document.currentScript;
  const projectId=script&&script.dataset.empireProject;
  if(!projectId)return;
  const endpoint='https://mvriklubjerxykzpgcyn.supabase.co/rest/v1/product_events';
  const key='sb_publishable_eRXhs6aSPHt7iQqJDyt4Mw_YzT15BYO';
  let visitor;
  try{visitor=localStorage.getItem('empire_visitor_id');if(!visitor){visitor=crypto.randomUUID();localStorage.setItem('empire_visitor_id',visitor)}}catch(e){visitor=crypto.randomUUID()}
  function track(eventName){
    const payload={project_id:projectId,visitor_id:visitor,event_name:eventName||'page_view',page_path:location.pathname.slice(0,500)};
    fetch(endpoint,{method:'POST',headers:{apikey:key,'Content-Type':'application/json',Prefer:'return=minimal'},body:JSON.stringify(payload),keepalive:true,mode:'cors'}).catch(function(){});
  }
  window.empireTrack=function(eventName){if(['signup','login','custom'].includes(eventName))track(eventName)};
  track('page_view');
})();