/* Peekboard landing page — plain JS, no dependencies */
(() => {
  'use strict';

  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const mqReduce = matchMedia('(prefers-reduced-motion: reduce)');
  let reduce = mqReduce.matches;

  /* ---------- scale the fixed-size stage to its container ---------- */
  const fit = $('#stageFit');
  const stage = $('#stage');
  const setScale = () => stage.style.setProperty('--s', (fit.clientWidth / 1000).toFixed(4));
  setScale();
  if ('ResizeObserver' in window) new ResizeObserver(setScale).observe(fit);
  else addEventListener('resize', setScale);

  /* ---------- scroll reveals ---------- */
  const countUp = (root) => {
    $$('[data-count]', root).forEach((el) => {
      const end = parseFloat(el.dataset.count);
      const dec = parseInt(el.dataset.dec || '0', 10);
      if (reduce) { el.textContent = end.toFixed(dec); return; }
      const t0 = performance.now();
      const dur = 1400;
      const step = (t) => {
        const p = Math.min(1, (t - t0) / dur);
        const e = 1 - Math.pow(1 - p, 3);
        el.textContent = (end * e).toFixed(dec);
        if (p < 1) requestAnimationFrame(step);
      };
      requestAnimationFrame(step);
    });
  };

  const revealEls = $$('.reveal');
  if ('IntersectionObserver' in window) {
    const io = new IntersectionObserver((entries) => {
      for (const e of entries) {
        if (!e.isIntersecting) continue;
        e.target.classList.add('in');
        countUp(e.target);
        io.unobserve(e.target);
      }
    }, { threshold: 0.15, rootMargin: '0px 0px -6% 0px' });
    revealEls.forEach((el) => io.observe(el));
  } else {
    revealEls.forEach((el) => { el.classList.add('in'); countUp(el); });
  }

  /* ---------- parallax + hero tilt ---------- */
  const pxEls = $$('[data-parallax]');
  let ticking = false;
  const update = () => {
    ticking = false;
    if (reduce) return;
    const vh = innerHeight;
    for (const el of pxEls) {
      const r = el.parentElement.getBoundingClientRect();
      if (r.bottom < -200 || r.top > vh + 200) continue;
      const offset = r.top + r.height / 2 - vh / 2;
      el.style.transform = `translate3d(0, ${(-offset * parseFloat(el.dataset.parallax)).toFixed(1)}px, 0)`;
    }
    const tilt = Math.max(0, 10 - scrollY / 32);
    fit.style.setProperty('--tilt', `${tilt.toFixed(2)}deg`);
  };
  const onScroll = () => { if (!ticking) { ticking = true; requestAnimationFrame(update); } };
  addEventListener('scroll', onScroll, { passive: true });
  addEventListener('resize', onScroll);
  update();

  /* ---------- hero loop: peek → zoom → back ---------- */
  const wall = $('#wall');
  const cards = [...wall.children];
  const zoom = $('#zoom');
  const hi = $('.hi', zoom);
  const cursor = $('#cursor');
  const esc = $('#esc');
  const steps = $$('#steps li');
  const target = $('[data-target]', wall);
  const tThumb = $('.thumb', target);
  const BAR = 44, W = 1000, H = 734;
  const EASE = 'cubic-bezier(.2,.8,.2,1)';
  const ZOOM_EASE = 'cubic-bezier(.32,.72,0,1)';

  let visible = true;
  let gen = 0;
  let cur = { x: 840, y: 700, s: 1 };

  const setStep = (name) => steps.forEach((li) => li.classList.toggle('on', li.dataset.step === name));
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  class Abort extends Error {}
  const guard = (g) => { if (g !== gen) throw new Abort(); };

  // Waits, and holds while the stage is off-screen or the tab is hidden.
  const wait = async (ms, g) => {
    await sleep(ms);
    guard(g);
    while (!visible || document.hidden) { await sleep(250); guard(g); }
  };

  // Runs an animation and keeps its end state without leaving fill animations behind.
  const run = (el, kf, opt) => {
    const a = el.animate(kf, { easing: EASE, fill: 'forwards', ...opt });
    return a.finished.then(() => {
      try { a.commitStyles(); } catch (_) { /* element not rendered */ }
      a.cancel();
    }, () => {});
  };

  const cursorT = (p) => `translate(${p.x}px, ${p.y}px) scale(${p.s})`;
  const moveCursor = (x, y, dur) => {
    const from = cursorT(cur);
    cur = { x, y, s: 1 };
    return run(cursor, [{ transform: from }, { transform: cursorT(cur) }], { duration: dur, easing: 'cubic-bezier(.45,0,.2,1)' });
  };

  const thumbRect = (hoverScale = 1) => {
    const x = target.offsetLeft + tThumb.offsetLeft;
    const y = target.offsetTop + tThumb.offsetTop;
    const w = tThumb.offsetWidth;
    const h = tThumb.offsetHeight;
    return { x: x - (w * (hoverScale - 1)) / 2, y: y - (h * (hoverScale - 1)) / 2, w: w * hoverScale, h: h * hoverScale };
  };
  const rectTransform = (r) => `translate(${r.x}px, ${r.y}px) scale(${r.w / W}, ${r.h / H})`;
  const rectRadius = (r) => `${(9 * W / r.w).toFixed(1)}px / ${(9 * H / r.h).toFixed(1)}px`;

  const resetStatic = () => {
    stage.classList.remove('zoomed');
    target.classList.remove('hover');
    [zoom, hi, wall, cursor, ...cards].forEach((el) => el.getAnimations().forEach((a) => a.cancel()));
    zoom.style.cssText = '';
    hi.style.cssText = '';
    wall.style.cssText = '';
    cursor.style.cssText = '';
    cards.forEach((c) => { c.style.cssText = ''; });
    tThumb.style.visibility = '';
    esc.classList.remove('pressed');
    wall.classList.add('ready');
    setStep(null);
  };

  const intro = async (g) => {
    setStep('peek');
    wall.classList.add('ready');
    await Promise.all(cards.map((c, i) =>
      c.animate(
        [{ opacity: 0, transform: 'translateY(48px) scale(.9)' }, { opacity: 1, transform: 'none' }],
        { duration: 850, delay: 150 + i * 75, easing: EASE, fill: 'backwards' }
      ).finished.catch(() => {})
    ));
    guard(g);
  };

  const zoomIn = async (g) => {
    const r = thumbRect(1.035);
    zoom.style.transform = rectTransform(r);
    zoom.style.borderRadius = rectRadius(r);
    zoom.style.visibility = 'visible';
    tThumb.style.visibility = 'hidden';
    target.classList.remove('hover');
    stage.classList.add('zoomed');
    setStep('zoom');
    run(cursor, [{ opacity: 1 }, { opacity: 0 }], { duration: 200 });
    run(wall, [{ opacity: 1, transform: 'none' }, { opacity: 0, transform: 'scale(.94)' }], { duration: 650 });
    const fadeHi = run(hi, [{ opacity: 0 }, { opacity: 1 }], { duration: 380, delay: 380 });
    await run(zoom, [
      { transform: rectTransform(r), borderRadius: rectRadius(r) },
      { transform: 'none', borderRadius: '0px' },
    ], { duration: 720, easing: ZOOM_EASE });
    await fadeHi;
    guard(g);
  };

  const zoomOut = async (g) => {
    const r = thumbRect(1);
    stage.classList.remove('zoomed');
    await run(hi, [{ opacity: 1 }, { opacity: 0 }], { duration: 160 });
    guard(g);
    run(wall, [{ opacity: 0, transform: 'scale(.94)' }, { opacity: 1, transform: 'none' }], { duration: 650, delay: 60 });
    await run(zoom, [
      { transform: 'none', borderRadius: '0px' },
      { transform: rectTransform(r), borderRadius: rectRadius(r) },
    ], { duration: 640, easing: ZOOM_EASE });
    guard(g);
    tThumb.style.visibility = '';
    zoom.style.visibility = 'hidden';
    wall.style.cssText = '';
  };

  const cycle = async (g) => {
    setStep('peek');
    const r = thumbRect();
    // cursor enters from an idle spot
    cur = { x: 860, y: 690, s: 1 };
    cursor.style.transform = cursorT(cur);
    await run(cursor, [{ opacity: 0 }, { opacity: 1 }], { duration: 300 });
    await wait(500, g);
    await moveCursor(r.x + r.w * 0.56, BAR + r.y + r.h * 0.6, 1050);
    guard(g);
    target.classList.add('hover');
    await wait(420, g);
    // click
    const p = { ...cur };
    await run(cursor, [
      { transform: cursorT(p) },
      { transform: cursorT({ ...p, s: 0.82 }) },
      { transform: cursorT(p) },
    ], { duration: 240 });
    guard(g);
    await zoomIn(g);
    await wait(1700, g);
    setStep('back');
    esc.classList.add('pressed');
    await wait(180, g);
    esc.classList.remove('pressed');
    await wait(120, g);
    await zoomOut(g);
    await wait(1700, g);
  };

  const start = async () => {
    const g = ++gen;
    resetStatic();
    if (reduce) return;
    try {
      await intro(g);
      await wait(700, g);
      for (;;) await cycle(g);
    } catch (e) {
      if (!(e instanceof Abort)) throw e;
    }
  };

  if ('IntersectionObserver' in window) {
    new IntersectionObserver(([e]) => { visible = e.isIntersecting; }, { threshold: 0.05 }).observe(fit);
  }

  const onReduceChange = () => {
    reduce = mqReduce.matches;
    if (reduce) {
      pxEls.forEach((el) => { el.style.transform = ''; });
      fit.style.removeProperty('--tilt');
    } else {
      update();
    }
    start();
  };
  if (mqReduce.addEventListener) mqReduce.addEventListener('change', onReduceChange);
  else if (mqReduce.addListener) mqReduce.addListener(onReduceChange);

  start();
})();
