// Shared-queue demo: jobs wait in one queue; any free runner takes the next one.
// Turning "This Mac" off works like `tart-runner stop`: running jobs finish, nothing new starts there.
(() => {
  const root = document.getElementById('demo');
  if (!root) return;
  const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
  const NAMES = ['typecheck', 'lint', 'unit tests', 'build images', 'e2e', 'secret scan', 'integration',
                 'web vitals', 'docs build', 'migrations check', 'a11y', 'release notes'];
  const queueEl = root.querySelector('.queue');
  const toggle = root.querySelector('#mac-on');
  const macLane = root.querySelector('.lane.mac');
  const countEl = { waiting: root.querySelector('[data-c=waiting]'), pool: root.querySelector('[data-c=pool]'), mac: root.querySelector('[data-c=mac]') };
  const lanes = {
    pool: [...root.querySelectorAll('.lane.pool .slot')].map(el => ({ el, job: null })),
    mac: [...root.querySelectorAll('.lane.mac .slot')].map(el => ({ el, job: null })),
  };
  const done = { pool: 0, mac: 0 };
  let queue = [], n = 0, macOn = true, sinceSpawn = 0, turn = 0;

  const chip = name => Object.assign(document.createElement('span'), { className: 'job', textContent: name });

  function spawn() {
    if (queue.length >= 7) return;
    const job = { name: NAMES[n++ % NAMES.length], dur: 4000 + Math.random() * 5000, left: 0 };
    queue.push(job);
    queueEl.append(job.chip = chip(job.name));
  }

  function freeSlots() {
    const pool = lanes.pool.filter(s => !s.job), mac = macOn ? lanes.mac.filter(s => !s.job) : [];
    // whichever runner asks first wins; alternate so neither pool is always first
    turn ^= 1;
    return turn ? [...mac, ...pool] : [...pool, ...mac];
  }

  function assign() {
    for (const slot of freeSlots()) {
      const job = queue.shift();
      if (!job) return;
      job.chip.remove();
      job.left = job.dur;
      slot.job = job;
      slot.el.innerHTML = `<div class="slot-inner"><div class="job"><span class="name"></span><span>running</span></div>${reduced ? '' : '<div class="bar"></div>'}</div>`;
      slot.el.querySelector('.name').textContent = job.name;
    }
  }

  function render() {
    countEl.waiting.textContent = queue.length;
    countEl.pool.textContent = done.pool;
    countEl.mac.textContent = done.mac;
  }

  function tick(dt) {
    sinceSpawn += dt;
    // arrivals outpace two runners, so the Mac visibly helps; with it off, the queue grows
    if (sinceSpawn > 1500) { sinceSpawn = 0; spawn(); }
    for (const [lane, slots] of Object.entries(lanes)) {
      for (const slot of slots) {
        if (!slot.job) continue;
        slot.job.left -= dt;
        const bar = slot.el.querySelector('.bar');
        if (bar) bar.style.transform = `scaleX(${Math.max(0, 1 - slot.job.left / slot.job.dur)})`;
        if (slot.job.left <= 0) { slot.job = null; done[lane]++; slot.el.innerHTML = ''; }
      }
    }
    assign();
    render();
  }

  toggle.addEventListener('change', () => {
    macOn = toggle.checked;
    macLane.classList.toggle('off', !macOn);
    root.querySelector('[data-mac-state]').textContent = macOn ? 'on' : 'off';
  });

  // seed a few jobs so the first view isn't empty
  for (let i = 0; i < 5; i++) spawn();
  assign(); render();

  const step = reduced ? 1000 : 100;
  setInterval(() => { if (!document.hidden) tick(step); }, step);
})();
