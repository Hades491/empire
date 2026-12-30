(() => {
  if (window.__empirePageTransition) return;
  window.__empirePageTransition = true;
  const style = document.createElement('style');
  style.textContent = `
    #empire-page-loader{position:fixed;inset:0;z-index:2147483647;display:grid;place-items:center;background:#fff;opacity:1;visibility:visible;transition:opacity .28s ease,visibility .28s ease}
    #empire-page-loader.is-hidden{opacity:0;visibility:hidden;pointer-events:none}
    #empire-page-loader .loader-inner{display:flex;flex-direction:column;align-items:center;gap:18px}
    #empire-page-loader .loader-mark{font:700 17px Arial,sans-serif;letter-spacing:4px;color:#090909}
    #empire-page-loader .loader-mark span{color:#090909}
    #empire-page-loader .loader-ring{width:36px;height:36px;border:2px solid #1113;border-top-color:#111;border-right-color:#111;border-radius:0;animation:empire-spin .75s linear infinite}
    #empire-page-loader .loader-caption{font:10px Arial,sans-serif;letter-spacing:2px;text-transform:uppercase;color:#555}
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
  const revealTargets=document.querySelectorAll('.panel,.project,.metric,.insight-card,.cap,.step,.story-art,.story-copy,.intro,.truth,.head,.hero-row');
  revealTargets.forEach((el,i)=>{el.style.opacity='0';el.style.transform='translateY(18px)';el.style.transition='opacity .65s ease,transform .65s ease';el.style.transitionDelay=(Math.min(i%5,4)*55)+'ms'});
  if('IntersectionObserver' in window){const observer=new IntersectionObserver(entries=>entries.forEach(entry=>{if(entry.isIntersecting){entry.target.style.opacity='1';entry.target.style.transform='none';observer.unobserve(entry.target)}}),{threshold:.08});revealTargets.forEach(el=>observer.observe(el))}else revealTargets.forEach(el=>{el.style.opacity='1';el.style.transform='none'});
  const floatTargets=document.querySelectorAll('[data-float],.story-art');let framePending=false;const parallax=()=>{if(framePending)return;framePending=true;requestAnimationFrame(()=>{framePending=false;if(matchMedia('(prefers-reduced-motion: reduce)').matches)return;floatTargets.forEach((el,i)=>{const rect=el.getBoundingClientRect();if(rect.bottom<0||rect.top>innerHeight)return;const offset=Math.max(-14,Math.min(14,(rect.top-innerHeight*.5)*-.02*(i%2?1:-1)));el.style.translate='0 '+offset+'px'})})};addEventListener('scroll',parallax,{passive:true});parallax();

})();