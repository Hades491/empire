(() => {
  if (window.__empirePageTransition) return;
  window.__empirePageTransition = true;
  const style = document.createElement('style');
  style.textContent = `
    #empire-page-loader{position:fixed;inset:0;z-index:2147483647;display:grid;place-items:center;background:#100d09;opacity:1;visibility:visible;transition:opacity .28s ease,visibility .28s ease}
    #empire-page-loader.is-hidden{opacity:0;visibility:hidden;pointer-events:none}
    #empire-page-loader .loader-inner{display:flex;flex-direction:column;align-items:center;gap:18px}
    #empire-page-loader .loader-mark{font:700 17px Arial,sans-serif;letter-spacing:4px;color:#f3ead8}
    #empire-page-loader .loader-mark span{color:#c8a66a}
    #empire-page-loader .loader-ring{width:36px;height:36px;border:2px solid #c8a66a33;border-top-color:#c8a66a;border-right-color:#e9d3a8;border-radius:50%;animation:empire-spin .75s linear infinite}
    #empire-page-loader .loader-caption{font:10px Arial,sans-serif;letter-spacing:2px;text-transform:uppercase;color:#a99d89}
    @keyframes empire-spin{to{transform:rotate(360deg)}}
    @media(prefers-reduced-motion:reduce){#empire-page-loader{transition:none}#empire-page-loader .loader-ring{animation-duration:1.8s}}
  `;
  document.head.appendChild(style);
  const overlay=document.createElement('div');
  overlay.id='empire-page-loader';
  overlay.setAttribute('aria-live','polite');
  overlay.setAttribute('aria-label','Loading EMPIRE page');
  overlay.innerHTML='<div class="loader-inner"><div class="loader-mark">◉ <span>EMPIRE</span></div><div class="loader-ring"></div><div class="loader-caption">Loading your workspace</div></div>';
  document.body.appendChild(overlay);
  let leaving=false;
  const hide=()=>{if(!leaving)overlay.classList.add('is-hidden')};
  if(document.readyState==='complete')setTimeout(hide,120);
  else window.addEventListener('load',()=>setTimeout(hide,140),{once:true});
  document.addEventListener('click',event=>{
    const a=event.target.closest('a[href]');
    if(!a||event.defaultPrevented||event.button!==0||event.metaKey||event.ctrlKey||event.shiftKey||event.altKey||a.target==='_blank'||a.hasAttribute('download'))return;
    const url=new URL(a.href,location.href);
    if(url.origin!==location.origin||url.pathname===location.pathname&&url.hash)return;
    leaving=true;overlay.classList.remove('is-hidden');
  },true);
  window.addEventListener('pageshow',()=>{leaving=false;setTimeout(hide,160)});
})();