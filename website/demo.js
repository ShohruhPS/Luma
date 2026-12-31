// Preserve existing bookmarks, including the install and feedback anchors.
if (location.hostname === 'luma-8ac.pages.dev') {
  const canonical = new URL(location.href);
  canonical.hostname = 'lumamac.pages.dev';
  location.replace(canonical.href);
}

// The preview runs locally. All tracks, files and device states are simulated.
const one = selector => document.querySelector(selector);
const all = selector => document.querySelectorAll(selector);
const island = one('#island');
const toggle = one('.toggle');
// Sample the native spring parameters once. CSS handles playback and reversals.
if (CSS.supports('transition-timing-function', 'linear(0, 1)')) {
  for (const [name, response, damping] of [['peek', .28, .66], ['open', .38, .68], ['close', .32, .78]]) {
    const root = Math.sqrt(1 - damping ** 2);
    const samples = Array.from({length: 41}, (_, i) => {
      if (i === 40) return 1;
      const t = 2 * Math.PI * 1.28 * i / 40;
      return (1 - Math.exp(-damping * t) * (Math.cos(root * t) + damping / root * Math.sin(root * t))).toFixed(4);
    });
    island.style.setProperty('--' + name, (response * 1.28) + 's linear(' + samples.join(',') + ')');
  }
}
const texts = {
  music: ['Now playing', 'Swipe across the track title or use the arrows to skip. Click the top edge to tuck the player away.', ''],
  timer: ['A timer in reach', 'Set a countdown, then tuck it into your notch while you work.', '◷'],
  buds: ['Switch earbuds', 'Check the charge of each earbud and the case when your device reports it. Click to reconnect a paired headset.', 'AirPods'],
  tray: ['File Shelf & AirDrop', 'On your Mac, drag a file to the notch and choose Shelf or AirDrop. Drag it back out when you need it.', '3 files'],
  power: ['Battery alerts', 'Plug in for a green charging alert. Unplug for an amber one. Get a heads-up at 15% and 10%.', '84%']
};
function expand(open) {
  clearTimeout(leave);
  island.classList.toggle('compact', !open);
  one('.panel:not([hidden])').inert = !open;
  toggle.setAttribute('aria-expanded', String(open));
  toggle.title = open ? 'Collapse notch' : 'Expand notch';
  toggle.setAttribute('aria-label',toggle.title);
  render();
}
function choose(mode) {
  resetPreview();
  island.dataset.mode = mode;
  all('.panel').forEach(el => el.hidden = el.id !== mode + '-panel');
  all('.chooser button').forEach(btn => btn.setAttribute('aria-pressed',String(btn.dataset.mode === mode)));
  const [heading, copy, glyph] = texts[mode];
  one('.description h2').textContent = heading;
  one('.description p').textContent = copy;
  one('#tiny-state').textContent = glyph;
  one('.toggle use').setAttribute('href', '#' + mode);
  expand(true);
}
all('.chooser button, [data-jump]').forEach(btn => {
  btn.onclick = () => choose(btn.dataset.mode || btn.dataset.jump);
});
toggle.onclick = () => expand(island.classList.contains('compact'));
one('.screen').onclick = e => { if (!island.contains(e.target) && !tour.contains(e.target)) expand(false); };
island.onkeydown = e => { if (e.key === 'Escape') { expand(false); toggle.focus(); } };
const tracks = [
  ['Let It Happen',467],
  ['Nangs',107],
  ['The Moment',255]
];
const range = one('input[type=range]');
let song = 0, playing = true, position = 85, anchor = Date.now();
const elapsed = () => Math.floor(position + (playing ? (Date.now() - anchor)/1000 : 0));
const stamp = n => Math.floor(n/60) + ':' + String(n%60).padStart(2,'0');
function change(step) {
  song = (song + step + tracks.length) % tracks.length;
  const [name,duration] = tracks[song];
  one('#song').textContent = name;
  if (!reduced.matches && island.dataset.mode === 'music' && !island.classList.contains('compact')) {
    island.animate([{scale:'1 1',translate:'0'}, {scale:'1.03 1',translate:step*5+'px',offset:.28},
      {scale:'.995 1',translate:-step+'px',offset:.72}, {scale:'1 1',translate:'0'}],
      {duration:380,easing:'ease-out'});
    one('.track-title').animate([{opacity:0,transform:'translateX('+step*10+'px)'},{opacity:1,transform:'none'}],300);
  }
  range.max = duration;
  position = 0;
  anchor = Date.now();
  render();
}
one('#prev').onclick = () => change(-1);
one('#next').onclick = () => change(1);
one('#playback').onclick = e => {
  position = elapsed();
  anchor = Date.now();
  playing = !playing;
  e.currentTarget.setAttribute('aria-label',playing ? 'Pause' : 'Play');
  one('#playback use').setAttribute('href',playing ? '#pause' : '#play');
  island.classList.toggle('paused',!playing);
  render();
};
range.oninput = () => { position = Number(range.value); anchor = Date.now(); render(); };
let minutes = 25, remaining = null, end = null, wake;
function adjust(n) {
  minutes = Math.min(99, Math.max(1, minutes + n));
  render();
}
one('#minus').onclick = () => adjust(-1);
one('#plus').onclick = () => adjust(1);
one('#reset').onclick = () => { remaining = end = null; render(); };
one('#start').onclick = () => {
  if (end) {
    remaining = Math.max(0,Math.ceil((end-Date.now())/1000));
    end = null;
  } else {
    end = Date.now() + (remaining || minutes*60)*1000;
  }
  render();
};
one('#connect').onclick = e => {
  const connecting = e.currentTarget.textContent === 'Connect';
  e.currentTarget.textContent = connecting ? 'Disconnect' : 'Connect';
  one('#levels').textContent = connecting ? 'L 98%   R 100%   Case 74%' : 'Disconnected';
  one('.pair').style.opacity = connecting ? '1' : '.7';
};
function render() {
  clearTimeout(wake);
  if (document.hidden || !inView) return;
  const mode = island.dataset.mode;
  if (mode === 'music' && !island.classList.contains('compact')) {
    const time = elapsed();
    if (time >= Number(range.max)) return change(1);
    range.value = time;
    range.style.setProperty('--pos',100*time/Number(range.max) + '%');
    one('#time').textContent = stamp(time);
    one('#left').textContent = '−' + stamp(range.max-time);
    if (playing) wake = setTimeout(render,1000);
  } else if (mode === 'timer') {
    if (end) {
      remaining = Math.max(0, Math.ceil((end-Date.now())/1000));
      if (remaining === 0) end = null;
    }
    const value = remaining == null ? minutes + ' min' : stamp(remaining);
    one('#clock').textContent = value;
    one('#tiny-state').textContent = value;
    one('#start').textContent = end ? 'Pause' : remaining ? 'Resume' : 'Start';
    one('#minus').disabled = remaining !== null || minutes === 1;
    one('#plus').disabled = remaining !== null || minutes === 99;
    if (end) wake = setTimeout(render,1000);
  }
}
// Demonstrate the same gestures the visitor can perform on this player.
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const tour = one('#tour');
const screenDemo = one('.screen');
let inView = false, automatic = !reduced.matches, stepIndex = 0, cue, leave;
const steps = [
  ['approach', 'Hover to peek', 850],
  ['peek', 'Hover to peek', 810],
  ['open', 'Click to expand', 2400],
  ['aim', 'Skip a track', 500],
  ['skip', 'Skip a track', 1550],
  ['leave', 'Move away to close', 650],
  ['close', 'Move away to close', 1350],
  ['swipe', 'Swipe between desktops', 760],
  ['return', 'Back to the music', 1650]
];
function advance() {
  const [action, label, duration] = steps[stepIndex];
  screenDemo.dataset.step = action;
  one('#tour span').textContent = label;
  island.classList.toggle('peek', action === 'peek');
  island.classList.toggle('tucked', action === 'swipe');
  if (action === 'approach' || action === 'close') expand(false);
  if (action === 'open') expand(true);
  if (action === 'skip') change(1);
  if (action === 'swipe') one('.wallpaper').classList.toggle('other');
  stepIndex = (stepIndex + 1) % steps.length;
  cue = setTimeout(advance, duration);
}
function runTour() {
  clearTimeout(cue);
  clearTimeout(leave);
  screenDemo.classList.toggle('resting', !inView || document.hidden);
  render();
  if (!automatic || !inView || document.hidden) return;
  stepIndex = 0;
  advance();
}
function setTour(enabled) {
  automatic = enabled;
  screenDemo.removeAttribute('data-step');
  island.classList.remove('peek', 'tucked');
  tour.title = enabled ? 'Pause notch demo' : 'Play notch demo';
  tour.setAttribute('aria-label',tour.title);
  one('#tour use').setAttribute('href',enabled ? '#pause' : '#play');
  one('#tour span').textContent = enabled ? 'Hover to peek' : 'Play demo';
  if (enabled) {
    resetPreview();
    if (island.dataset.mode !== 'music') choose('music');
    if (!playing) one('#playback').click();
  }
  runTour();
}
function takeOver(event) {
  if (automatic && !tour.contains(event.target)) setTour(false);
}
one('#features').addEventListener('pointerdown', takeOver, true);
one('#features').addEventListener('focusin', takeOver);
one('#features').addEventListener('keydown', takeOver, true);
island.onpointerenter = e => {
  clearTimeout(leave);
  if (e.pointerType === 'mouse') takeOver(e);
};
island.onpointerleave = e => {
  if (e.pointerType === 'mouse' && !automatic && !e.buttons && !island.querySelector(':focus-visible')) {
    leave = setTimeout(() => expand(false), 180);
  }
};
tour.onclick = () => setTour(!automatic);
function motionPreference() {
  tour.hidden = reduced.matches;
  if (reduced.matches) {
    setTour(false);
    expand(true);
  }
}
if (automatic) expand(false);
motionPreference();
reduced.addEventListener('change', motionPreference);
new IntersectionObserver(([entry]) => {
  inView = entry.isIntersecting;
  runTour();
}).observe(screenDemo);
document.addEventListener('visibilitychange', runTour);
function openInstall() {
  if (location.hash === '#install') one('#install').open = true;
}
one('.signing').onclick = () => one('#install').open = true;
window.addEventListener('hashchange',openInstall);
openInstall();

const form = one('#feedback-form');
const message = one('#message');
const statusLine = one('#status');
message.oninput = () => {
  one('#count').textContent = message.value.length + ' / 1200';
  statusLine.textContent = '';
};
form.onsubmit = async event => {
  event.preventDefault();
  const button = form.querySelector('button[type="submit"]');
  if (button.disabled) return;
  if (!message.value.trim()) {
    statusLine.textContent = 'Write a note before sending.';
    return;
  }
  statusLine.textContent = 'Sending…';
  button.disabled = message.readOnly = true;
  try {
    const response = await fetch('/api/feedback', {
      method:'POST', credentials:'omit', headers:{'Content-Type':'application/json'},
      body:JSON.stringify(Object.fromEntries(new FormData(form))), signal:AbortSignal.timeout(12000)
    });
    if (response.status === 429) {
      statusLine.textContent = 'Duplicate note or busy inbox. Please wait a minute before trying again.';
      return;
    }
    if (response.status !== 204) throw new Error();
    form.reset();
    message.oninput();
    statusLine.textContent = 'Thanks! Your note was sent privately.';
  } catch {
    statusLine.textContent = 'Couldn’t confirm delivery. Your draft is still here. Try again later.';
  } finally {
    button.disabled = message.readOnly = false;
  }
};

// All effects here stay inside the simulated desktop.
let lockCue, unlockCue;
function resetPreview() {
  clearTimeout(lockCue);
  clearTimeout(unlockCue);
  screenDemo.classList.remove('cinema');
  delete screenDemo.dataset.session;
  island.inert = false;
  one('#fullscreen-demo').setAttribute('aria-pressed','false');
  one('#fullscreen-demo').textContent = 'Full screen';
  one('#lock-demo').disabled = false;
}
one('#glow').onclick = e => {
  const off = island.classList.toggle('no-glow');
  e.currentTarget.setAttribute('aria-pressed',String(!off));
  choose('music');
};
one('#lock-demo').onclick = e => {
  resetPreview();
  clearTimeout(leave);
  e.currentTarget.disabled = true;
  island.inert = true;
  screenDemo.dataset.session = 'lock';
  lockCue = setTimeout(() => screenDemo.dataset.session = 'unlock', 920);
  unlockCue = setTimeout(resetPreview, 2000);
};
one('#fullscreen-demo').onclick = e => {
  const enable = !screenDemo.classList.contains('cinema');
  resetPreview();
  if (!enable) return;
  clearTimeout(leave);
  screenDemo.classList.add('cinema');
  island.inert = true;
  e.currentTarget.setAttribute('aria-pressed','true');
  e.currentTarget.textContent = 'Exit full screen';
};
let swipeStart;
island.addEventListener('pointerdown', e => {
  if (e.isPrimary && !e.target.closest('input, button, a') && island.dataset.mode === 'music') {
    swipeStart = {id:e.pointerId, x:e.clientX, y:e.clientY};
    island.setPointerCapture(e.pointerId);
  }
});
island.addEventListener('pointercancel', () => swipeStart = null);
island.addEventListener('pointerup', e => {
  if (swipeStart?.id !== e.pointerId) return;
  const dx = e.clientX - swipeStart.x, dy = e.clientY - swipeStart.y;
  swipeStart = null;
  if (Math.abs(dx) > 42 && Math.abs(dx) > Math.abs(dy)*1.6) change(dx < 0 ? 1 : -1);
});
all('.ideas button').forEach(button => button.onclick = () => {
  const idea = 'Feature request — ' + button.textContent;
  if (!message.value.includes(idea)) message.value = (message.value.trimEnd() + '\n' + idea).trim().slice(0,1200);
  message.oninput();
  message.focus();
});
