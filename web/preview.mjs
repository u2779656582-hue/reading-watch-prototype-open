import { duration, elapsed, getProbe, newSession, togglePause } from './timer.mjs';

const get = id => document.getElementById(id);
const key = 'back-to-reading-preview-v1';
let state;
try { state = JSON.parse(localStorage.getItem(key)) || {}; } catch { state = {}; }
let reading = state.reading ?? null;
let history = Array.isArray(state.history) ? state.history : [];
let shownProbe = null;

function save() {
  try { localStorage.setItem(key, JSON.stringify({ reading, history })); } catch { }
}

function finish() {
  if (!reading) return;
  history = [...history, { ...reading, finishedAt: Date.now() }];
  reading = null;
  shownProbe = null;
  save();
  render();
}

function render() {
  get('setup').hidden = !!reading;
  get('session').hidden = !reading;
  if (!reading) {
    get('history').textContent = history.length ? `本机已记录 ${history.length} 场会话。` : '';
    return;
  }
  const now = Date.now();
  const seconds = elapsed(reading, now);
  if (seconds >= duration) { finish(); return; }
  const left = Math.ceil(duration - seconds);
  get('current-task').textContent = reading.task;
  get('clock').textContent = `${String(Math.floor(left / 60)).padStart(2, '0')}:${String(left % 60).padStart(2, '0')}`;
  get('progress').value = seconds;
  get('pause').textContent = reading.runningSince === null ? '继续' : '暂停';
  get('recovery').hidden = !reading.recovery;
  get('recovery').textContent = reading.recovery ? `接着做：${reading.task}` : '';
  const probe = getProbe(reading, now, document.visibilityState === 'visible');
  get('probe').hidden = !probe;
  if (probe && probe.presentedAt === null) { probe.presentedAt = now; save(); }
  if (probe && probe !== shownProbe) get('question').focus();
  shownProbe = probe;
}

get('setup').addEventListener('submit', event => {
  event.preventDefault();
  const task = get('task').value.trim();
  if (task) { reading = newSession(task, Date.now()); save(); render(); }
});
get('pause').addEventListener('click', () => { if (reading) { reading = togglePause(reading, Date.now()); save(); render(); } });
get('finish').addEventListener('click', finish);
for (const [label, value] of [['在任务上', 'onTask'], ['刚才走神', 'wandered'], ['脑子空白', 'blank'], ['被打断', 'interrupted'], ['在休息', 'resting'], ['不确定', 'unsure'], ['跳过', null]]) {
  const button = document.createElement('button');
  button.type = 'button';
  button.textContent = label;
  button.addEventListener('click', () => {
    if (!reading || !shownProbe) return;
    shownProbe.answer = value;
    shownProbe.answeredAt = value ? Date.now() : null;
    shownProbe.expired = !value;
    reading.recovery = value === 'wandered';
    save();
    render();
  });
  get('answers').append(button);
}
document.addEventListener('visibilitychange', render);
setInterval(render, 500);
render();
