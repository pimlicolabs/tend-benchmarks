(() => {
const $ = s => document.querySelector(s);
const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
// The columns of every table and chart. A second tend version, when one is
// picked to compare with, is a fourth: 'tend2'.
const BASE = ['tend', 'ansible', 'pyinfra'];
let TOOLS = BASE;
const NAME = {tend: 'tend', ansible: 'Ansible', pyinfra: 'pyinfra'};
// What each tool calls a step of its config.
const UNIT = {tend: 'resource', tend2: 'resource', ansible: 'task', pyinfra: 'operation'};
const STEP = {
  check_fresh: ['Preview on a fresh host', 'Dry run of v1 before anything is there'],
  apply_v1: ['First deploy', 'Apply v1 to a fresh host'],
  noop_v1: ['Repeat apply', 'Apply v1 again with zero reported changes'],
  check_clean: ['Clean check', 'Dry run on the converged host with zero reported changes'],
  drift_check: ['Drift check', 'Dry run after hand edits on the host'],
  drift_fix: ['Drift repair', 'Apply v1 after the hand edits'],
  apply_v2: ['Config edit', 'Apply the edited config to a host running v1'],
  noop_v2: ['Repeat after edit', 'Apply v2 again with zero reported changes'],
};
// SEL holds the runs picked in the header. RUN and D.cases are the first one's
// (the code and notes as they were when it ran), with the second's
// tend added as 'tend2'.
let D = null, RUN = null, SEL = {run: null, cmp: null};
const ui = {scope: 'regular', step: 'apply_v1', total: false};

const secs = x => x == null ? '–' : x < 60 ? `${x.toFixed(1)} s` : `${Math.floor(Math.round(x) / 60)} m ${String(Math.round(x) % 60).padStart(2, '0')} s`;
const num = x => x == null ? '–' : String(x);
const single = () => D.cases.filter(c => !c.fleet_of);
const st = (c, t) => c.tools[t] && c.tools[t].static;
const SV = {
  lines: m => m.v1.lines_total, units: m => m.v1.units, escapes: m => m.v1.escapes,
  v2_diff: m => m.v2_diff_lines, removals: m => m.removal_steps_added,
};
function sv(c, t, key) {
  const snap = RUN && RUN.static && RUN.static[c.id] && RUN.static[c.id][t];
  if (snap) return snap[key];
  const m = st(c, t);
  return m ? SV[key](m) : null;
}
const res = (id, t) => RUN && RUN.cases[id] && RUN.cases[id][t];
const med = (id, t, step) => { const r = res(id, t); return r && r.steps[step] ? r.steps[step].median : null; };

// Totals over the cases every tool has a value for, so no tool is summed over fewer cases.
function totals(get, cases) {
  const ok = cases.filter(c => TOOLS.every(t => get(c, t) != null));
  const sum = {};
  TOOLS.forEach(t => { sum[t] = ok.reduce((a, c) => a + get(c, t), 0); });
  return {sum, n: ok.length};
}

function bars(vals, fmt) {
  const v = TOOLS.map(t => vals[t]).filter(x => x != null);
  const max = Math.max(...v, 1e-9);
  return TOOLS.map(t => {
    const x = vals[t];
    const w = x == null ? 0 : Math.max(1.5, 100 * x / max);
    return `<div class="row"><span class="lab">${esc(NAME[t])}</span><div class="track"><div class="fill t-${t}" style="width:${w}%"></div></div><span class="val">${x == null ? '–' : esc(fmt(x))}</span></div>`;
  }).join('');
}

// --- markdown, enough for the repository's own docs ---
function md(src) {
  const inline = s => esc(s)
    .replace(/`([^`]+)`/g, '<code>$1</code>')
    .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
    .replace(/\[([^\]]+)\]\(((?:https?:\/\/|#)[^)\s]*)\)/g, '<a href="$2">$1</a>');
  const L = String(src || '').split('\n');
  const out = [];
  let i = 0;
  const special = l => /^(```|#{1,4}\s|\s*\||\s*([-*]|\d+\.)\s+)/.test(l);
  while (i < L.length) {
    const l = L[i];
    if (l.startsWith('```')) {
      const buf = []; i++;
      while (i < L.length && !L[i].startsWith('```')) buf.push(L[i++]);
      i++;
      out.push(`<pre>${esc(buf.join('\n'))}</pre>`);
      continue;
    }
    const h = l.match(/^(#{1,4})\s+(.*)/);
    if (h) { const n = Math.min(h[1].length + 1, 4); out.push(`<h${n}>${inline(h[2])}</h${n}>`); i++; continue; }
    if (/^\s*\|/.test(l)) {
      const rows = [];
      while (i < L.length && /^\s*\|/.test(L[i])) rows.push(L[i++]);
      const cells = r => r.trim().replace(/^\||\|$/g, '').split('|').map(c => c.trim());
      const body = rows.slice(1).filter(r => !/^\s*\|?\s*:?-{2,}/.test(r));
      out.push(`<div class="scroll"><table><thead><tr>${cells(rows[0]).map(c => `<th>${inline(c)}</th>`).join('')}</tr></thead><tbody>${body.map(r => `<tr>${cells(r).map(c => `<td>${inline(c)}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`);
      continue;
    }
    if (/^\s*([-*]|\d+\.)\s+/.test(l)) {
      const ordered = /^\s*\d+\./.test(l);
      const items = [];
      while (i < L.length && (/^\s*([-*]|\d+\.)\s+/.test(L[i]) || (/^\s{2,}\S/.test(L[i]) && items.length))) {
        if (/^\s*([-*]|\d+\.)\s+/.test(L[i])) items.push(L[i].replace(/^\s*([-*]|\d+\.)\s+/, ''));
        else items[items.length - 1] += ' ' + L[i].trim();
        i++;
      }
      const tag = ordered ? 'ol' : 'ul';
      out.push(`<${tag}>${items.map(x => `<li>${inline(x)}</li>`).join('')}</${tag}>`);
      continue;
    }
    if (!l.trim()) { i++; continue; }
    const buf = [];
    while (i < L.length && L[i].trim() && !special(L[i])) buf.push(L[i++]);
    out.push(`<p>${inline(buf.join(' '))}</p>`);
  }
  return `<div class="md">${out.join('')}</div>`;
}

// --- views ---
const VERIFIED = {
  apply_v1: 'First deploy',
  drift_fix: 'Drift repair',
  apply_v2: 'Config edit',
};
const REPEATS = {
  noop_v1: 'After first deploy',
  noop_v2: 'After config edit',
};
const PREVIEWS = {
  check_fresh: 'Fresh host · finished',
  check_clean: 'Clean host · empty',
  drift_check: 'After drift · finished',
  more_changes: 'More changes than clean',
};
const EMPTY = ['noop_v1', 'noop_v2', 'check_clean'];

const measured = () => D.cases.filter(c => RUN?.cases[c.id]);
const byTool = f => TOOLS.map(t => f(t)).join('');
const toolHeads = () => byTool(t => `<th class="n c-${t}" scope="col">${esc(NAME[t])}</th>`);
// The release HTML links to the files used in the run until the viewer starts.
const staticPage = typeof document === 'undefined';
const repo = 'https://github.com/pimlicolabs/tend-benchmarks';
const files = () => `${repo}/tree/${esc(RUN.bench_commit)}/cases`;
const method = staticPage ? `${repo}#what-is-measured` : '#method';
const caseURL = c => staticPage ? `${files()}/${esc(c.id)}` : `#case-${esc(c.id)}`;
const caseLink = (c, title = c.id) => `<a href="${caseURL(c)}">${esc(title)}</a>`;
const step = (c, t, key) => res(c.id, t)?.steps[key];

// A stopped dry run has no usable count. It can still have shown a diff.
function checks(cases, labels, title) {
  const rows = Object.entries(labels).map(([key, label]) => {
    const cells = TOOLS.map(t => {
      const xs = cases.map(c => step(c, t, key)).filter(Boolean);
      const sum = k => xs.reduce((a, x) => a + x[k], 0);
      const n = sum('n'), total = sum('attempts'), stopped = sum('stopped');
      if (!total) return null;
      return `<td class="n">${n}/${total}${stopped ? `<small>${stopped} stopped</small>` : ''}</td>`;
    });
    if (!cells.some(Boolean)) return '';
    return `<tr><th scope="row">${label}</th>${cells.map(x => x || '<td class="n">–</td>').join('')}</tr>`;
  }).join('');
  if (!rows) return '';
  return `<div class="scroll"><table class="checks" aria-label="${esc(title)}"><thead><tr><th>${esc(title)}</th>${toolHeads()}</tr></thead><tbody>${rows}</tbody></table></div>`;
}

function exceptions(cases, labels) {
  return byTool(t => {
    const affected = cases.filter(c => Object.keys(labels).some(key => {
      const x = step(c, t, key);
      return x && x.n < x.attempts;
    }));
    return affected.length ? `<p class="exceptions"><strong>${esc(NAME[t])}</strong> · ${affected.map(c => caseLink(c)).join(', ')}</p>` : '';
  });
}

function scopeCases(cases) {
  const fleet = c => c.fleet || c.fleet_of;
  const scale = c => c.tags?.includes('scale');
  const edited = cases.filter(c => !c.fleet_of);
  const groups = [
    ['regular', 'Single host', cases.filter(regular)],
    ['scale', '100 files', cases.filter(scale)],
    ['fleet', 'Three hosts', cases.filter(fleet)],
    ['all', 'All cases', cases],
  ];
  // Earlier runs predate the removal tags and always included cleanup.
  if (RUN.separate_preview) {
    groups.push(['keep', 'Edit without removal', edited.filter(c => !c.tags.includes('removal'))],
                ['remove', 'Edit with removal', edited.filter(c => c.tags.includes('removal'))]);
  }
  return groups.filter(([, , cs]) => cs.length);
}

function median(values) {
  const v = values.slice().sort((a, b) => a - b);
  const mid = Math.floor(v.length / 2);
  return v.length % 2 ? v[mid] : (v[mid - 1] + v[mid]) / 2;
}

function timeCell(c, t, key) {
  const x = step(c, t, key);
  if (!x) return '–';
  if (!x.n) {
    if (x.stopped === x.attempts) return 'Stopped';
    return EMPTY.includes(key) ? 'Not empty' : 'Unverified';
  }
  return `${secs(x.median)}<small>${x.n > 1 ? `${secs(x.min)}–${secs(x.max)}` : ''}${x.n < x.attempts ? ` · ${x.n}/${x.attempts}` : ''}</small>`;
}

// Each tool gets the same cases, and each case the same weight in the median.
function timings(cases, selection = ui) {
  const groups = scopeCases(cases);
  const [scope, , cs] = groups.find(([k]) => k === selection.scope) || groups[0];
  const keys = D.steps.filter(k => cs.some(c => TOOLS.some(t => step(c, t, k))));
  if (!keys.length) return '<p>No timed steps in this selection.</p>';
  const key = keys.includes(selection.step) ? selection.step : keys[0];
  const {common, values} = timeSummary(cs, key, selection.total);
  const rows = cs.map(c => {
    const edit = c.fleet_of ? 'Deploy and repeat only' : c.tags.includes('removal') || !RUN.separate_preview ? 'Edit with removal' : 'Edit without removal';
    return `<tr><td>${caseLink(c, c.title)}<small>${edit}${!common.includes(c) ? ' · excluded from summary' : ''}</small></td>${byTool(t => `<td class="n">${timeCell(c, t, key)}</td>`)}</tr>`;
  }).join('');
  const controls = staticPage ? '' : `<div class="controls">
    <label>Workload<select id="scope">${groups.map(([k, l, xs]) => `<option value="${k}" ${k === scope ? 'selected' : ''}>${l} (${xs.length})</option>`).join('')}</select></label>
    <label>Step<select id="step">${keys.map(k => `<option value="${k}" ${k === key ? 'selected' : ''}>${esc(STEP[k][0])}</option>`).join('')}</select></label>
    <label>Summary<select id="aggregate"><option value="median">Median across cases</option><option value="sum" ${selection.total ? 'selected' : ''}>Sum across cases</option></select></label>
  </div>`;
  return `${controls}
  <div class="timing-summary" aria-live="polite">
    <div><h3>${esc(STEP[key][0])}</h3><p class="note">${esc(STEP[key][1])}. ${common.length} of ${plural(cs.length, 'case')} included.</p></div>
    ${common.length ? `<div class="chart">${bars(values, secs)}</div>` : '<p>No case has a full set of comparable timings for this step.</p>'}
  </div>
  <div class="scroll"><table class="matrix times"><thead><tr><th>Case</th>${toolHeads()}</tr></thead><tbody>${rows}</tbody></table></div>`;
}

// The headline and the explorer use the same matched cases. A repeat, for
// example, counts only when every tool reported zero in every repetition.
function timeSummary(cases, key, total = false) {
  const reps = t => t === 'tend2' ? SEL.cmp.reps : RUN.reps;
  const common = cases.filter(c => TOOLS.every(t => step(c, t, key)?.n === reps(t)));
  const values = Object.fromEntries(TOOLS.map(t => {
    const times = common.map(c => med(c.id, t, key));
    return [t, !times.length ? null : total ? times.reduce((a, x) => a + x, 0) : median(times)];
  }));
  return {common, values};
}

const regular = c => !c.fleet && !c.fleet_of && !c.tags?.includes('scale');
const timeLink = (key, scope = 'regular') => `#times/${scope}/${key}/median`;
const featuredSteps = [
  ['apply_v2', 'Config edit'],
  ['drift_fix', 'Drift repair'],
  ['noop_v1', 'Repeat apply'],
  ['apply_v1', 'First deploy'],
];
const otherSteps = {scale: 'apply_v2', fleet: 'apply_v1'};

// Without JavaScript the same links open native disclosures for each
// comparison. Keep the first table open and avoid nonfunctional selects.
function timingViews(cases) {
  if (!staticPage) return timings(cases);
  const views = featuredSteps.map(([key, label]) => ['regular', key, label]);
  for (const [scope, label] of scopeCases(cases)) {
    if (otherSteps[scope]) views.push([scope, otherSteps[scope], label]);
  }
  return views.map(([scope, key, label]) => {
    const section = `<div id="${timeLink(key, scope).slice(1)}">${timings(cases, {scope, step: key})}</div>`;
    return key === ui.step && scope === ui.scope ? section : `<details><summary>${label}</summary>${section}</details>`;
  }).join('');
}

// All bars in this table share a zero baseline and a single scale.
function performance(cases) {
  const cs = cases.filter(regular);
  const rows = featuredSteps.map(([key, label]) => ({key, label, ...timeSummary(cs, key)}));
  const edit = rows[0];
  const ready = !SEL.cmp && cs.length > 0 && edit.common.length === cs.length
    && RUN.expected && RUN.completed === RUN.expected && RUN.separate_preview;
  const max = Math.max(...rows.flatMap(row => Object.values(row.values)), 0.01);
  const table = rows.filter(row => row.common.length).map(({key, label, values, common}) => `
    <tr><th scope="row"><a href="${timeLink(key)}">${label}</a><small>${plural(common.length, 'case')}</small></th>${byTool(t => `
      <td><span>${secs(values[t])}</span><div class="track" aria-hidden="true"><div class="fill t-${t}" style="width:${100 * values[t] / max}%"></div></div></td>`)}</tr>`).join('');
  const other = scopeCases(cases).filter(([id]) => otherSteps[id])
    .map(([id, label]) => `<a href="${timeLink(otherSteps[id], id)}">${label}</a>`);
  const board = table ? `<div class="board">
    <div class="titlebar">Single host · median time</div>
    <div class="highlights">
      <div class="scroll"><table aria-label="Median time per single-host task">
        <thead><tr><th>Task</th>${toolHeads()}</tr></thead><tbody>${table}</tbody>
      </table></div>
      <p>Each case ran ${plural(RUN.reps, 'time')}. Repeat times include only cases where all tools reported zero changes. <a href="${method}">How we tested</a></p>
      ${other.length ? `<div class="other-times">Other workloads ${other.join('')}</div>` : ''}
    </div>
  </div>` : '';
  let title = 'tend, Ansible and pyinfra';
  let lead = `Compare first deploys, repeat applies, repairs and edits on Ubuntu hosts. ${RUN.separate_preview ? '' : 'In this run the preview used the same host as the first deploy.'}`;
  if (ready) {
    title = `tend applied changes in <span>${edit.values.tend.toFixed(1)} seconds</span>`;
    lead = `That’s the median across ${plural(cs.length, 'single-host case')}.`;
    const wins = t => cs.filter(c => TOOLS.every(other =>
      t === other || med(c.id, t, edit.key) < med(c.id, other, edit.key)));
    const tend = wins('tend').length;
    if (tend) lead += ` tend was fastest in ${tend} of ${cs.length}.`;
    const labels = {baseline: 'the baseline update', 'docker-compose': 'the Docker upgrade'};
    for (const t of ['ansible', 'pyinfra']) {
      const fastest = wins(t);
      if (!fastest.length) continue;
      const tasks = fastest.length <= 2
        ? fastest.map(c => caseLink(c, labels[c.id] || c.id)).join(' and ')
        : plural(fastest.length, 'case');
      lead += ` ${esc(NAME[t])} was fastest for ${tasks}.`;
    }
  }
  return `<section class="intro"><div class="wrap hero">
    <div class="summary">
      <div><p class="eyebrow">Linux configuration benchmarks</p><h1>${title}</h1></div>
      <p class="lead">${lead}</p>
      <div class="actions"><a href="${ready ? timeLink(edit.key) : '#times'}">${ready ? 'Compare edits' : 'Compare times'}</a><a href="${staticPage ? files() : '#configs'}">Read configs</a></div>
      <div class="legend">${byTool(t => `<span class="c-${t}">${esc(NAME[t])} ${esc(versionOf(t))}</span>`)}</div>
    </div>
    ${board}
  </div></section>`;
}

function instanceExample(cases) {
  const c = cases.find(c => c.id === 'app-instances');
  if (!c || SEL.cmp || !timeSummary([c], 'apply_v2').common.length) return '';
  // Show the actual map edit from the measured files. The service template
  // also changes, so the full diff and the description cover both files.
  const hunk = c.tools.tend.diff.split('\n--- ')[0].split('\n').slice(3).join('\n').trimEnd();
  if (!/^-\s+beta\s+=/m.test(hunk) || !/^\+\s+delta\s+=/m.test(hunk)) return '';
  return `<section class="band figures"><div class="wrap example">
    <div>
      <p class="eyebrow">Service management</p>
      <h2>Retire a service by deleting one line</h2>
      <p>Remove <code>beta</code> from the instance map. On the next apply, tend uses its saved state to stop the service and remove its systemd unit, account, files and directory.</p>
      <p>The Ansible and pyinfra configs specify what to remove. The full edit also adds <code>delta</code>, moves <code>gamma</code> to another port and changes the shared service unit.</p>
      <a href="${caseURL(c)}${staticPage ? '' : '/diff'}">Compare the three edits →</a>
    </div>
    <div>
      <div class="file"><div class="fh"><code>main.hcl</code><span>tend · instance map</span></div>${diffBlock(hunk)}</div>
      <div class="scroll"><table aria-label="Full edit across the service instances">
        <thead><tr><th>Full edit</th>${toolHeads()}</tr></thead>
        <tbody><tr><td>Lines changed</td>${byTool(t => `<td class="n">${num(sv(c, t, 'v2_diff'))}</td>`)}</tr>
        <tr><td>Median time</td>${byTool(t => `<td class="n">${secs(med(c.id, t, 'apply_v2'))}</td>`)}</tr></tbody>
      </table></div>
    </div>
  </div></section>`;
}

function overview() {
  const cs = measured();
  if (!cs.length) return `<section class="band wrap"><h1>tend, Ansible and pyinfra</h1>
    <p class="lead">No measurements yet. <a href="${staticPage ? files() : '#configs'}">Compare the configurations</a> or read <a href="${method}">how to run the benchmarks</a>.</p></section>`;
  const edits = cs.filter(c => !c.fleet_of);
  const removed = edits.filter(c => c.tags.includes('removal')).length;
  const env = RUN.environment;
  const mix = RUN.separate_preview
    ? `The ${edits.length} edits include ${edits.length - removed} that keep all managed resources and ${removed} that remove at least one.`
    : 'In this run every edit includes a removal.';
  const group = (title, intro, labels, header) => `<div><h3>${title}</h3><p class="note">${intro}</p>
    ${checks(cs, labels, header)}${exceptions(cs, labels)}</div>`;
  const metrics = [['lines', 'Lines of config', 'Code and templates in v1'], ['v2_diff', 'Lines edited', 'Additions and deletions for v2'],
    ['escapes', 'Shell commands', 'Explicit calls out to a shell or command']].map(([k, title, note]) => {
      const {n, sum} = totals((c, t) => sv(c, t, k), edits);
      return n ? `<div class="metric"><h3>${title}<small>${note} · ${plural(n, 'case')}</small></h3>${bars(sum, num)}</div>` : '';
    }).join('');
  return `
  ${SEL.cmp && !!RUN.separate_preview !== !!SEL.cmp.separate_preview ? '<p class="wrap notyet">These runs have different edits and preview setups. Treat their times separately.</p>' : ''}
  ${performance(cs)}
  ${instanceExample(cs)}
  <section id="times" class="band"><div class="wrap">
    <p class="eyebrow">Wall time</p><h2>How long did it take?</h2>
    <p class="lead">${RUN.separate_preview ? 'Fresh previews and first deploys start on independently prepared hosts.' : 'First deploys here used the preview host, except in the deploy-only fleet case.'} The 100-file and three-host cases have separate views. ${mix}</p>
    <div id="timings">${timingViews(cs)}</div>
    <p class="note caveat">Each row shows the median and range of eligible times. The summary uses a case only when every tool has all repetitions for the step. Verification time is excluded. Small differences can be noise on shared CPUs. <a href="${method}">How we tested</a></p>
    <p class="meta"><a href="${staticPage ? 'data.json' : '#runs'}">${esc(RUN.id)}</a> · ${esc(env.image)} · ${esc(env.target_size)} · ${esc(env.region)} · ${RUN.lanes} lanes · ${RUN.expected ? `${RUN.completed}/${RUN.expected} scenarios completed` : 'run in progress'}${esc(reusedNote(RUN))}</p>
  </div></section>
  <section class="band figures"><div class="wrap">
    <p class="eyebrow">Verification</p><h2>What did each tool get right?</h2>
    <div class="reports">
      ${group('Verified on the host', 'The same script checks each apply. For fleets, every host must pass. The short fleet case ends after the repeat.', VERIFIED, 'Verified')}
      ${group('Repeat applies', 'We applied each config a second time and counted runs that reported zero changes.', REPEATS, 'Zero changes')}
      ${group('Previews', 'The last row compares reported changes before and after drift when both previews finished.', PREVIEWS, 'Dry runs')}
    </div>
    <p class="note caveat">Links identify exceptions. A stopped preview can show a partial diff. A completed preview can miss changes. Only first deploys, repairs and edits have independent host checks.</p>
  </div></section>
  <section class="band"><div class="wrap">
    <p class="eyebrow">Implementation</p><h2>What did we write?</h2>
    <p class="lead">These counts describe the code. Each <a href="${staticPage ? files() : '#cases'}">case</a> explains which settings the tool manages directly and which need scripts. Explicit absence is a desired state, just like presence.</p>
    <div class="metrics">${metrics}</div>
    <p class="note caveat">Line counts include Ansible task names and skip comments. Command counts include read-only Ansible probes and omit pyinfra facts. <a href="${staticPage ? files() : '#configs'}">Read the configs and edits side by side</a>.</p>
  </div></section>`;
}

function versionOf(t) {
  if (t === 'tend2') return '';
  if (RUN && t === 'tend') return SEL.cmp ? '' : RUN.tend_name;
  if (RUN && RUN.tools && RUN.tools[t] && RUN.tools[t].version) return RUN.tools[t].version;
  return '';
}

function casesView() {
  const cards = D.cases.map(c => {
    const ls = TOOLS.map(t => st(c, t) ? `<span class="c-${t}">${NAME[t]} ${st(c, t).v1.lines_total}</span>` : '').filter(Boolean).join(' · ');
    return `<a class="card" href="#case-${esc(c.id)}"><h3>${esc(c.title || c.id)}</h3><p>${esc(c.summary || '')}</p>${ls ? `<p>${ls} lines</p>` : ''}<div class="tags">${(c.tags || []).map(x => `<span>${esc(x)}</span>`).join('')}</div></a>`;
  }).join('');
  return `<section class="band"><div class="wrap"><h1>Cases</h1><p class="lead" style="margin:12px 0 22px">We deploy v1, edit the host by hand, repair it and apply a revised config. The removal tag marks edits that drop a managed resource. The shorter fleet case runs only the first deploy and a repeat.</p><div class="cards">${cards}</div></div></section>`;
}

function codeBlock(text) { return `<pre>${esc(text)}</pre>`; }

// Strings and comments in the tools' own languages. Templates and assets stay
// plain: there a '#' or a quote can mean anything.
const TOKEN = /"""[\s\S]*?"""|<<-?(\w+)\n[\s\S]*?\n[ \t]*\1\b|"(?:\\.|[^"\\\n])*"|(?<!\w)'(?:\\.|[^'\\\n])*'|(?<=^|\s)#.*/gm;

// Code for a narrow column: a long line wraps, and goes on two characters
// deeper than it began. cls gives a line a class.
function wrapBlock(text, {tokens = false, cls = () => ''} = {}) {
  const src = String(text ?? '').replace(/\n+$/, '');
  let html = '', at = 0;
  const put = (s, c) => { html += s.split('\n').map(x => c && x ? `<span class="${c}">${esc(x)}</span>` : esc(x)).join('\n'); };
  if (tokens) for (const m of src.matchAll(TOKEN)) {
    put(src.slice(at, m.index));
    put(m[0], m[0][0] === '#' ? 'cmt' : 'str');
    at = m.index + m[0].length;
  }
  put(src.slice(at));
  const raw = src.split('\n');
  return `<pre class="cfg">${html.split('\n').map((l, i) => `<span class="ln ${cls(raw[i])}" style="--in:${raw[i].match(/^\s*/)[0].length + 2}ch">${l}\n</span>`).join('')}</pre>`;
}

function diffBlock(text) {
  if (!text) return '<p class="note">v2 is identical to v1.</p>';
  return wrapBlock(text, {cls: l => l.startsWith('@@') ? 'hunk' : (l.startsWith('+') && !l.startsWith('+++')) ? 'add' : (l.startsWith('-') && !l.startsWith('---')) ? 'del' : ''});
}

const plural = (n, word) => `${n} ${word}${n === 1 ? '' : 's'}`;

function fileBlock(f, lines) {
  if (f.kind === 'asset') return `<details class="inline"><summary><code>${esc(f.path)}</code> · copied as is</summary>${wrapBlock(f.content)}</details>`;
  return `<div class="file"><div class="fh"><code>${esc(f.path)}</code><span>${f.kind === 'template' ? 'template · ' : ''}${plural(lines ?? '–', 'line')}</span></div>${wrapBlock(f.content, {tokens: f.kind === 'code'})}</div>`;
}

// The tools' configs for one case next to each other, a column each: v1, or
// the edit to v2.
function columns(c, view = 'v1', current = []) {
  return `<div class="cols">${TOOLS.filter(t => c.tools[t]).map(t => {
    const x = c.tools[t], s = x.static;
    const size = view === 'diff' ? `${plural(s.v2_diff_lines, 'line')} changed` : `${plural(s.v1.lines_total, 'line')} · ${plural(s.v1.units, UNIT[t])}`;
    const body = view === 'diff' ? diffBlock(x.diff)
      : x.v1.map(f => fileBlock(f, (s.v1.files.find(y => y.path === f.path) || {}).lines)).join('');
    const label = current.includes(t) ? `${t.startsWith('tend') ? 'tend' : NAME[t]} · current` : NAME[t];
    return `<div class="col"><div class="colhead"><h3 class="c-${t}">${esc(label)}</h3><span>${size}</span></div>${body}</div>`;
  }).join('')}</div>`;
}

const hasCode = c => TOOLS.some(t => c.tools[t]);

// Which tools' files differ between two snapshots of a case.
const code = (c, t) => c && c.tools[t] ? JSON.stringify([c.tools[t].v1, c.tools[t].diff]) : '';
const changedTools = (a, b) => BASE.filter(t => code(a, t) !== code(b, t));
const newestRun = () => D.runs[D.runs.length - 1];
// Only Configs substitutes the current files for the latest run. Label them
// per column so a direct link or a comparison still identifies the source.
function configCases() {
  const now = D.snapshots.current, newest = newestRun();
  if (!now || !newest || (SEL.run !== newest && SEL.cmp !== newest)) return D.cases;
  const by = cs => Object.fromEntries(cs.map(c => [c.id, c]));
  const measured = by(casesOf(newest));
  if (SEL.run === newest) {
    const shown = by(D.cases);
    return now.map(c => ({
      ...c, tools: {...c.tools, tend2: shown[c.id]?.tools.tend2},
      current: changedTools(c, measured[c.id]),
    }));
  }
  const current = by(now);
  return D.cases.map(c => {
    const latest = current[c.id];
    if (!latest || code(latest, 'tend') === code(measured[c.id], 'tend')) return c;
    return {...c, tools: {...c.tools, tend2: latest.tools.tend}, current: ['tend2']};
  });
}

function codeSection(c, currentLink, view) {
  if (!hasCode(c)) return '';
  return `<section class="band" id="code"><div class="wrap wide">
    <h2>${RUN ? 'Benchmarked files' : 'The implementations'}</h2>
    ${currentLink}
    <div class="tabs" role="tablist"><button role="tab" data-view="v1" aria-selected="${view === 'v1'}">v1</button><button role="tab" data-view="diff" aria-selected="${view === 'diff'}">Edit to v2</button></div>
    ${columns(c, view)}
  </div></section>`;
}

// From the most basic case to the most complex: by the lines all three tools
// need for it together, then by their steps.
function bySize(cases) {
  const sum = (c, key) => BASE.reduce((n, t) => n + (c.tools[t] ? st(c, t).v1[key] : 0), 0);
  return cases.slice().sort((a, b) => sum(a, 'lines_total') - sum(b, 'lines_total') || sum(a, 'units') - sum(b, 'units'));
}

function configsView() {
  const cs = bySize(configCases().filter(hasCode));
  return `<section class="band"><div class="wrap">
    <h1>Configs side by side</h1>
    <p class="lead" style="margin:12px 0 18px">Compare each tool’s first deploy (v1). Cases are ordered by the total lines across all three tools, excluding blank lines and comments.</p>
    ${cs.some(c => c.current?.length) ? `<p class="notyet"><strong>Current configs.</strong> Files marked “current” changed after the ${esc(newestRun().tend_name)} run and haven’t been benchmarked yet. Each case links to the files we timed.</p>` : ''}
    <nav class="jump" aria-label="Cases">${cs.map(c => `<a href="#configs-${esc(c.id)}">${esc(c.title || c.id)}</a>`).join('')}</nav>
  </div></section>
  ${cs.map(c => `<section class="band" id="configs-${esc(c.id)}"><div class="wrap wide">
    <h2>${esc(c.title || c.id)}</h2>
    <p class="lead" style="margin:8px 0 16px">${esc(c.summary || '')} ${D.cases.some(x => x.id === c.id) ? `<a href="#case-${esc(c.id)}">Timings, files and the edit to v2</a>` : ''}</p>
    ${columns(c, 'v1', c.current)}
  </div></section>`).join('')}`;
}

// A fleet case with roles: its hosts, and what the edit does to them.
function fleetLine(f) {
  const role = Object.fromEntries(f.v2.map(h => [h.name, h.role]));
  const moved = f.v1.filter(h => role[h.name] !== h.role).map(h => `${h.name} becomes ${role[h.name]}`);
  return `Runs on ${f.v1.length} hosts, which each tool reads from the same hosts.json: ${f.v1.map(h => `${h.name} (${h.role})`).join(', ')}. Every step is one command of the tool for all of them, checked on each host.${moved.length ? ` In v2 ${moved.join(', ')}.` : ''}`;
}

function caseView(id, view) {
  const c = D.cases.find(x => x.id === id);
  if (!c) return `<section class="band"><div class="wrap"><h1>No case “${esc(id)}”</h1></div></section>`;
  const config = configCases().find(x => x.id === c.id);
  const currentLink = config?.current?.length
    ? `<p style="margin-top:12px"><a href="#configs-${esc(c.id)}">See the updated configs</a> · changed since the ${esc(newestRun().tend_name)} run</p>`
    : '';
  const impl = c.fleet_of ? D.cases.find(x => x.id === c.fleet_of) : c;
  const steps = (c.fleet_of ? ['apply_v1', 'noop_v1'] : D.steps).map(s => {
    const vals = Object.fromEntries(TOOLS.map(t => [t, med(c.id, t, s)]));
    if (TOOLS.every(t => vals[t] == null)) return '';
    const spread = TOOLS.map(t => { const r = res(c.id, t); const v = r && r.steps[s]; return v && v.n > 1 ? `${NAME[t]} ${secs(v.min)}–${secs(v.max)}` : ''; }).filter(Boolean).join(' · ');
    const ex = TOOLS.map(t => { const r = res(c.id, t); const v = r && r.steps[s]; return v && v.n < v.attempts ? `${NAME[t]} ${v.attempts - v.n}` : ''; }).filter(Boolean).join(', ');
    return `<div class="step"><h3>${esc(STEP[s][0])}</h3><p>${esc(STEP[s][1])}${c.fleet ? ` · all ${c.fleet.v1.length} hosts in one command` : ''}${spread ? ` · range ${esc(spread)}` : ''}${ex ? ` · excluded attempts: ${esc(ex)}` : ''}</p>${bars(vals, secs)}</div>`;
  }).join('');

  const outcomes = [checks([c], VERIFIED, 'Verified'), checks([c], REPEATS, 'Zero changes'),
    checks([c], PREVIEWS, 'Dry runs')].join('');
  const statRows = impl && !c.fleet_of ? [
    ['Lines (code + templates)', t => st(c, t).v1.lines_total],
    ['  code', t => st(c, t).v1.lines.code],
    ['  templates', t => st(c, t).v1.lines.template],
    ['Lines in static files', t => st(c, t).v1.lines.asset],
    ['Characters (no whitespace)', t => st(c, t).v1.chars],
    ['Resources / tasks / operations', t => st(c, t).v1.units],
    ['Shell escape hatches', t => st(c, t).v1.escapes],
    ['Lines changed for v2', t => st(c, t).v2_diff_lines],
    ['Explicit removal steps added', t => st(c, t).removal_steps_added],
  ].map(([l, f]) => `<tr><td>${esc(l)}</td>${TOOLS.map(t => `<td class="n">${c.tools[t] ? num(f(t)) : '–'}</td>`).join('')}</tr>`).join('') : '';

  const failures = TOOLS.map(t => { const r = res(c.id, t); return r && (r.verify_failures.length || r.errors) ? `<li class="c-${t}"><strong>${NAME[t]}</strong>: ${r.verify_failures.map(esc).join('; ')} ${r.errors ? esc(r.errors + ' scenario error(s)') : ''}</li>` : ''; }).join('');

  const notes = TOOLS.filter(t => c.tools[t] && (c.tools[t].notes || c.tools[t].judge)).map(t => {
    const n = c.tools[t].notes || {}, j = c.tools[t].judge;
    return `<div><h3 class="c-${t}">${NAME[t]}</h3>
      ${j ? `<p style="margin:8px 0">${esc(j.rationale)}</p>` : ''}
      ${(n.gaps || []).length ? `<p class="note" style="margin-top:8px">Missing building blocks</p><ul class="plain">${n.gaps.map(g => `<li><strong>${esc(g.missing)}</strong> — ${esc(g.workaround)}</li>`).join('')}</ul>` : ''}
      ${(n.limitations || []).length ? `<p class="note" style="margin-top:8px">Limitations</p><ul class="plain">${n.limitations.map(x => `<li>${esc(x)}</li>`).join('')}</ul>` : ''}
      ${n.notes ? `<details class="inline"><summary>Implementation notes${n.attempts != null ? ` · ${esc(n.attempts)} attempts to a passing scenario` : ''}</summary><p style="font-size:14px;white-space:pre-line">${esc(n.notes)}</p></details>` : ''}
      ${(n.review || []).length ? `<details class="inline"><summary>Review notes</summary><ul class="plain">${n.review.map(x => `<li>${esc(x)}</li>`).join('')}</ul></details>` : ''}
    </div>`;
  }).join('');

  return `
  <section class="band"><div class="wrap">
    <p class="note"><a href="#cases">Cases</a></p>
    <h1 style="margin-top:8px">${esc(c.title || c.id)}</h1>
    <p class="lead" style="margin-top:12px">${esc(c.summary || '')}</p>
    <div class="tags">${(c.tags || []).map(x => `<span>${esc(x)}</span>`).join('')}</div>
    ${currentLink}
    ${c.fleet_of ? `<p class="lead" style="margin-top:12px">Runs the <a href="#case-${esc(c.fleet_of)}">${esc(c.fleet_of)}</a> implementations against 3 hosts at once.</p>` : ''}
    ${c.fleet ? `<p class="lead" style="margin-top:12px">${esc(fleetLine(c.fleet))}</p>` : ''}
  </div></section>
  <section class="band"><div class="wrap two">
    <div><h2>Time per step</h2><div class="legend" style="margin:10px 0 16px">${TOOLS.map(t => `<span class="c-${t}">${NAME[t]}</span>`).join('')}</div><div class="steps">${steps || '<p class="note">No timings in this run.</p>'}</div></div>
    <div>
      <h2>Outcomes</h2>
      <p class="meta">Each row counts successes out of attempts. An interrupted preview can still show a diff. Comparing change counts requires two completed previews.</p>
      <div class="outcomes">${outcomes || '<p class="note">No results in this run.</p>'}</div>
      ${failures ? `<p class="note" style="margin-top:12px">Checks that failed</p><ul class="plain">${failures}</ul>` : ''}
      ${statRows ? `<h2 style="margin-top:28px">The code</h2><div class="scroll" style="margin-top:14px"><table><thead><tr><th></th>${TOOLS.map(t => `<th class="n c-${t}">${NAME[t]}</th>`).join('')}</tr></thead><tbody>${statRows}</tbody></table></div>` : ''}
    </div>
  </div></section>
  ${notes ? `<section class="band"><div class="wrap"><h2>How the configs express state</h2><p class="lead">AI review of the code below. Explicit absence and automatic cleanup both express the intended state.</p><div class="reviews">${notes}</div></div></section>` : ''}
  ${c.fleet_of ? '' : codeSection(c, currentLink, view)}
  <section class="band"><div class="wrap">
    <details open><summary>Specification</summary>${md(c.spec)}</details>
    ${c.verify ? `<details><summary>verify.sh</summary>${codeBlock(c.verify)}</details>` : ''}
    ${c.drift ? `<details><summary>drift.sh</summary>${codeBlock(c.drift)}</details>` : ''}
  </div></section>`;
}

// Comparison of tend releases, with each release's own configs.
const VSTATS = [
  ['lines', 'Lines of configuration', c => sv(c, 'tend', 'lines'), num],
  ['units', 'Steps to read', c => sv(c, 'tend', 'units'), num],
  ['v2_diff', 'Lines changed for the edit', c => sv(c, 'tend', 'v2_diff'), num],
  ['escapes', 'Shell escape hatches', c => sv(c, 'tend', 'escapes'), num],
  ...Object.keys(STEP).map(s => [s, STEP[s][0], c => med(c.id, 'tend', s), secs]),
].map(([key, label, get, fmt]) => ({key, label, get, fmt, time: key in STEP}));

// tend's numbers in one run: {key: {case id: value}}, with the fleet case apart.
const versionStats = r => withRun(r, null, () => {
  const by = (cs, m) => Object.fromEntries(cs.map(c => [c.id, m.get(c)]));
  const fleet = D.cases.filter(c => c.fleet_of);
  return {
    single: Object.fromEntries(VSTATS.map(m => [m.key, by(single(), m)])),
    fleet: Object.fromEntries(VSTATS.filter(m => m.time).map(m => [m.key, by(fleet, m)])),
    step: Object.fromEntries(D.cases.map(c => [c.id, (res(c.id, 'tend') || {}).steps || {}])),
  };
});

// One metric in several runs, summed over the cases every one of them has.
function across(cols, m, part = 'single') {
  const ids = Object.keys(cols[0][part][m.key]).filter(id => cols.every(x => x[part][m.key][id] != null));
  return {n: ids.length, v: cols.map(x => ids.length ? ids.reduce((a, id) => a + x[part][m.key][id], 0) : null)};
}

function acrossVersions() {
  const cols = D.runs.map(versionStats);
  const row = m => {
    const x = across(cols, m);
    return `<tr><td>${esc(m.label)} <span class="note">· ${x.n} cases</span></td>${x.v.map(v => `<td class="n">${v == null ? '–' : esc(m.fmt(v))}</td>`).join('')}</tr>`;
  };
  return `<h2 style="margin-top:32px">tend across versions</h2><p class="lead" style="margin:8px 0 14px">tend alone, each version with the configs written for it. Times are sums of per-case medians over the cases with eligible times in every version.</p>
  <div class="scroll"><table><thead><tr><th></th>${D.runs.map(r => `<th class="n">${esc(optionName(r))}</th>`).join('')}</tr></thead><tbody>${VSTATS.map(row).join('')}</tbody></table></div>`;
}

// Totals of the same tool differed by up to 9% between two runs.
const isNoise = pct => Math.round(100 * Math.abs(pct)) < 10;
const signed = (x, f = String) => `${x > 0 ? '+' : '−'}${f(Math.abs(x))}`;

function change(m, a, b) {
  if (a == null || b == null) return '<span class="note">–</span>';
  const pct = a ? (b - a) / a : null;
  if (m.fmt(a) === m.fmt(b)) return '<span class="note">same</span>';
  if (m.time && isNoise(pct)) return `<span class="note">${Math.round(100 * pct) ? `${signed(Math.round(100 * pct))}%` : 'same'}</span>`;
  const text = m.time ? `${signed(Math.round(100 * pct))}%`
    : signed(b - a) + (pct == null ? '' : ` (${signed(Math.round(100 * pct))}%)`);
  return `<span class="${b < a ? 'yes' : 'no'}">${text}</span>`;
}

// One case, before and after. A time counts as changed only when the
// repetitions of the two runs do not overlap.
function caseChange(m, id, A, B) {
  const part = A.single[m.key] && id in A.single[m.key] || B.single[m.key] && id in B.single[m.key] ? 'single' : 'fleet';
  const val = X => ((X[part] || {})[m.key] || {})[id];
  const a = val(A), b = val(B), sa = A.step[id] && A.step[id][m.key], sb = B.step[id] && B.step[id][m.key];
  const show = (v, s) => v != null ? esc(m.fmt(v)) : s && s.attempts ? 'excluded' : '–';
  const ta = show(a, sa), tb = show(b, sb);
  if (ta === tb) return `<td class="n"><span class="note">${ta}</span></td>`;
  let cls = 'note';
  if (a == null || b == null) cls = tb === 'excluded' ? 'no' : ta === 'excluded' ? 'yes' : 'note';
  else if (!m.time || sa.max < sb.min || sb.max < sa.min) cls = b < a ? 'yes' : 'no';
  return `<td class="n"><span class="note">${ta} →</span> <span class="${cls}">${tb}</span></td>`;
}

function compareView() {
  // always from the earlier run to the later one, whichever is picked first
  const [ra, rb] = [SEL.run, SEL.cmp].sort((x, y) => D.runs.indexOf(x) - D.runs.indexOf(y));
  const A = versionStats(ra), B = versionStats(rb);
  const M = Object.fromEntries(VSTATS.map(m => [m.key, m]));
  const tot = key => across([A, B], M[key]).v;
  const fewer = (key, what) => { const [a, b] = tot(key); return a == null || a === b ? '' : `${Math.abs(b - a)} ${b < a ? 'fewer' : 'more'} ${what}`; };
  const [fa, fb] = tot('apply_v1');
  const different = !!ra.separate_preview !== !!rb.separate_preview;
  const speed = different || !fa || !fb ? '' : isNoise(fb / fa - 1) ? 'first deploys take about as long' : `first deploys take ${Math.round(100 * Math.abs(fb / fa - 1))}% ${fb < fa ? 'less' : 'more'} time`;
  const said = [fewer('escapes', 'shell escape hatches'), fewer('lines', 'lines of configuration'), speed].filter(Boolean).join(', ');
  const row = (m, part, label) => {
    const x = across([A, B], m, part);
    return x.n ? `<tr><td>${esc(label || m.label)}${part === 'fleet' || x.n === cases ? '' : ` <span class="note">· ${x.n} of ${cases} cases</span>`}</td>${x.v.map(v => `<td class="n">${esc(m.fmt(v))}</td>`).join('')}<td class="n">${change(m, ...x.v)}</td></tr>` : '';
  };
  const fleetCase = D.cases.find(c => c.fleet_of), cases = single().length;
  const head = `<thead><tr><th></th><th class="n">${esc(shortName(ra, rb))}</th><th class="n">${esc(shortName(rb, ra))}</th><th class="n">Change</th></tr></thead>`;
  const per = ['lines', 'escapes', 'apply_v1', 'noop_v1', 'apply_v2'].map(k => M[k]);
  const short = {lines: 'Lines', escapes: 'Escape hatches', apply_v1: 'First deploy', noop_v1: 'Repeat', apply_v2: 'Edit (v2)'};
  return `<section class="band"><div class="wrap">
    <h1>tend ${esc(shortName(ra, rb))} → ${esc(shortName(rb, ra))}</h1>
    ${different ? '<p class="notyet">The edits and first deploy setup changed between these runs. Differences cannot be attributed to the tool version alone.</p>' : ''}
    ${said ? `<p class="sub" style="margin-top:14px">${esc(said[0].toUpperCase() + said.slice(1))}.</p>` : ''}
    <p class="lead" style="margin-top:12px">Choose two versions above to compare each with its own configs. The other pages show both alongside Ansible and pyinfra.</p>
  </div></section>
  <section class="band"><div class="wrap two">
    <div><h2>The configs</h2><div class="scroll" style="margin-top:14px"><table>${head}<tbody>${VSTATS.filter(m => !m.time).map(m => row(m, 'single')).join('')}</tbody></table></div></div>
    <div><h2>The times</h2><div class="scroll" style="margin-top:14px"><table>${head}<tbody>${VSTATS.filter(m => m.time).map(m => row(m, 'single')).join('')}${fleetCase ? row(M.apply_v1, 'fleet', fleetCase.title) : ''}</tbody></table></div>
    <p class="note" style="margin-top:10px">Sums of per-case medians, over the cases with eligible times in both versions. Changes below 10% are grey. Even larger differences can be noise.</p></div>
  </div></section>
  <section class="band"><div class="wrap">
    <h2>Every case</h2>
    <p class="lead" style="margin:8px 0 16px">Green indicates a decrease, red an increase. A time is coloured only when the two versions' repetitions do not overlap. With ${esc(Math.min(ra.reps, rb.reps))} repetitions these differences can still be noise. “Excluded” means no attempt met the timing criteria.</p>
    <div class="scroll"><table class="matrix"><thead><tr><th>Case</th>${per.map(m => `<th class="n">${short[m.key]}</th>`).join('')}</tr></thead><tbody>${D.cases.map(c => `<tr><td><a href="#case-${esc(c.id)}">${esc(c.title || c.id)}</a></td>${per.map(m => caseChange(m, c.id, A, B)).join('')}</tr>`).join('')}</tbody></table></div>
  </div></section>`;
}

function runsView() {
  if (!D.runs.length) return '<section class="band"><div class="wrap"><h1>Runs</h1><p class="lead" style="margin-top:12px">No runs yet. Start one with <code>./bench run</code>.</p></div></section>';
  const tot = r => {
    return withRun(r, null, () => ({f: totals((c, t) => med(c.id, t, 'apply_v1'), single()), n: totals((c, t) => med(c.id, t, 'noop_v1'), single())}));
  };
  const rows = D.runs.slice().reverse().map(r => {
    const x = tot(r);
    const v = t => r.tools && r.tools[t] ? r.tools[t].version : '–';
    return `<tr><td><a href="?run=${encodeURIComponent(r.id)}#overview">${esc(r.id)}</a></td><td>${esc(r.label || '')}${r.reused ? ` <span class="note">${esc(r.reused.tools.map(t => NAME[t]).join(', '))} from ${esc(r.reused.runs.join(', '))}</span>` : ''}</td><td><code>${esc((r.bench_commit || '').slice(0, 7))}${r.bench_dirty ? '+' : ''}</code></td><td>${esc(v('tend'))}</td><td>${esc(v('ansible'))}</td><td>${esc(v('pyinfra'))}</td><td class="n">${esc(r.reps)}</td>${TOOLS.map(t => `<td class="n">${secs(x.f.n ? x.f.sum[t] : null)}</td>`).join('')}${TOOLS.map(t => `<td class="n">${secs(x.n.n ? x.n.sum[t] : null)}</td>`).join('')}</tr>`;
  }).join('');
  const trend = D.runs.length > 2 ? acrossVersions()
    : D.runs.length > 1 ? '<p style="margin-top:20px"><a href="#compare">Compare the two tend versions</a></p>' : '';
  return `<section class="band"><div class="wrap"><h1>Runs</h1><p class="lead" style="margin:12px 0 20px">The Bench column identifies the commit that supplied the cases and implementations. Times here sum the medians of full cases with eligible timings for every tool. Select a run to see individual cases and the method used for first deploys.</p>
  <div class="scroll"><table><thead><tr><th>Run</th><th>Label</th><th title="commit of this repository: cases and implementations">Bench</th><th>tend</th><th>Ansible</th><th>pyinfra</th><th class="n">Reps</th>${TOOLS.map(t => `<th class="n c-${t}">First deploy ${NAME[t]}</th>`).join('')}${TOOLS.map(t => `<th class="n c-${t}">No-op ${NAME[t]}</th>`).join('')}</tr></thead><tbody>${rows}</tbody></table></div>${trend}</div></section>`;
}

function methodView() {
  return `<section class="band"><div class="wrap"><h1>How we tested</h1>${md(D.method.replace(/^# .+\n/, ''))}</div></section>`;
}

function render() {
  let h = decodeURIComponent(location.hash.slice(1)) || 'overview';
  if (h === 'times' || h.startsWith('times/')) {
    const [, scope, key, aggregate] = h.split('/');
    if (scope) {
      ui.scope = scope;
      ui.step = key || 'apply_v1';
      ui.total = aggregate === 'sum';
    }
    h = 'overview';
  }
  if (h === 'compare' && D.runs.length < 2) {
    h = 'overview';
    history.replaceState(null, '', '#overview');
  }
  let html;
  if (h === 'overview') html = overview();
  else if (h === 'cases') html = casesView();
  else if (h === 'configs' || h.startsWith('configs-')) html = configsView();
  else if (h === 'compare') { if (!SEL.cmp) select(SEL.run, otherRun(SEL.run)); html = compareView(); }
  else if (h === 'runs') html = withRun(SEL.run, null, runsView);
  else if (h === 'method') html = methodView();
  else if (h === 'code') return;
  else if (h.startsWith('case-')) {
    const [id, view] = h.slice(5).split('/');
    html = caseView(id, view === 'diff' ? 'diff' : 'v1');
  }
  else html = overview();
  $('#app').innerHTML = html;
  document.querySelectorAll('.top nav a').forEach(a => {
    const k = a.getAttribute('href').slice(1);
    a.toggleAttribute('aria-current', k === h || (k === 'cases' && h.startsWith('case-')) || (k === 'configs' && h.startsWith('configs-')));
    if (a.hasAttribute('aria-current')) a.setAttribute('aria-current', 'page');
  });
}

const casesOf = r => D.snapshots[r ? r.bench_commit : 'current'] || [];

function setRuns(run, cmp) {
  SEL = {run, cmp};
  TOOLS = cmp ? ['tend', 'tend2', 'ansible', 'pyinfra'] : BASE;
  NAME.tend = cmp ? `tend ${shortName(run, cmp)}` : 'tend';
  NAME.tend2 = cmp ? `tend ${shortName(cmp, run)}` : '';
  RUN = run;
  D.cases = casesOf(run);
  if (!cmp) return;
  const add = (own, other) => Object.fromEntries(Object.entries(own || {}).map(([id, x]) => [id, {...x, tend2: ((other || {})[id] || {}).tend}]));
  RUN = {...run, cases: add(run.cases, cmp.cases), static: add(run.static, cmp.static)};
  const theirs = Object.fromEntries(casesOf(cmp).map(c => [c.id, c.tools.tend]));
  D.cases = D.cases.map(c => theirs[c.id] ? {...c, tools: {...c.tools, tend2: theirs[c.id]}} : c);
}

// f with other runs picked, then back.
function withRun(run, cmp, f) {
  const was = SEL;
  setRuns(run, cmp);
  try { return f(); } finally { setRuns(was.run, was.cmp); }
}

// "v0.2.6" or "main", for labels; two builds of main go by their commits.
function shortName(r, other) {
  const s = x => x.tend_name.split(/[ ,]/)[0];
  if (s(r) !== s(other)) return s(r);
  const sha = x => ((x.tools.tend || {}).version || '').slice(0, 7);
  return sha(r) !== sha(other) ? sha(r) : `${s(r)} ${r.label || r.id}`;
}

// What to compare a run with when the reader has not said: the one before it.
function otherRun(r) {
  const i = D.runs.indexOf(r);
  return D.runs[i - 1] || D.runs[i + 1] || null;
}

// The first eight digits of a run ID give its measurement date.
function reusedNote(r) {
  if (!r.reused) return '';
  const day = id => id.replace(/^(\d{4})(\d\d)(\d\d).*/, '$1-$2-$3');
  return ` · ${r.reused.tools.map(t => NAME[t]).join(' and ')} measured on ${r.reused.runs.map(day).join(', ')}, with the same configs and versions`;
}

// A version benchmarked more than once is told apart by the run's label.
function optionName(r) {
  const twice = D.runs.filter(x => x.tend_name === r.tend_name).length > 1;
  return r.tend_name.replace(/, unreleased$/, '') + (twice ? ` · ${r.label || r.id}` : '');
}

function select(run, cmp) {
  setRuns(run, cmp === run ? null : cmp);
  $('#run').value = run ? run.id : '';
  $('#cmp').value = SEL.cmp ? SEL.cmp.id : '';
  document.body.classList.toggle('cmp', !!SEL.cmp);
}

const runById = id => D.runs.find(r => r.id === id) || null;

// Picking the version it is compared with swaps the two.
function pickRun(id) {
  const run = runById(id) || D.runs[D.runs.length - 1] || null;
  select(run, SEL.cmp === run ? SEL.run : SEL.cmp);
}

function pickCompare(id) {
  const cmp = runById(id);
  if (cmp && cmp === SEL.run) select(SEL.cmp || otherRun(cmp), cmp);
  else select(SEL.run, cmp);
}

// A link from a release announcement must keep selecting that run after newer releases.
function keepRun() {
  const url = new URL(location.href);
  url.searchParams.set('run', SEL.run.id);
  if (SEL.cmp) url.searchParams.set('compare', SEL.cmp.id);
  else url.searchParams.delete('compare');
  history.replaceState(null, '', url);
}

if (staticPage) {
  D = require('./data.json');
  setRuns(newestRun(), null);
  process.stdout.write(overview());
  return;
}

if (!$('#app').firstElementChild) $('#app').innerHTML = '<div class="wrap"><p class="lead">Loading results…</p></div>';
$('#app').addEventListener('change', e => {
  const {id, value} = e.target;
  if (id === 'scope') {
    ui.scope = value;
    if (['keep', 'remove'].includes(value)) ui.step = 'apply_v2';
  } else if (id === 'step') ui.step = value;
  else if (id === 'aggregate') ui.total = value === 'sum';
  else return;
  $('#timings').innerHTML = timings(measured());
  // A shared link opens the same table, including its workload and summary.
  const path = ['times', $('#scope').value, $('#step').value, $('#aggregate').value];
  history.replaceState(null, '', '#' + path.join('/'));
  document.getElementById(id)?.focus({preventScroll: true});
});
$('#app').addEventListener('click', e => {
  const b = e.target.closest('button[data-view]');
  if (b) {
    const base = location.hash.split('/')[0];
    history.replaceState(null, '', base + (b.dataset.view === 'diff' ? '/diff' : ''));
    const y = window.scrollY;
    render();
    window.scrollTo(0, y);
    return;
  }
});
$('#run').addEventListener('change', e => { pickRun(e.target.value); keepRun(); render(); });
$('#cmp').addEventListener('change', e => {
  pickCompare(e.target.value);
  keepRun();
  // the Compare page needs two versions
  if (!SEL.cmp && location.hash === '#compare') location.hash = 'overview'; else render();
});
function jump() {
  const [id, view] = decodeURIComponent(location.hash.slice(1)).split('/');
  const at = id.startsWith('case-') && view === 'diff' ? $('#code')
    : (id === 'times' || id.startsWith('configs-')) && document.getElementById(id);
  if (at) at.scrollIntoView(); else window.scrollTo(0, 0);
}

// Column heads stick below the header, whose height depends on how it wraps.
const headSize = new ResizeObserver(() => {
  const top = $('.top');
  document.documentElement.style.setProperty('--top', `${getComputedStyle(top).position === 'sticky' ? top.offsetHeight : 0}px`);
});
headSize.observe($('.top'));


fetch('data.json').then(r => r.json()).then(d => {
  D = d;
  const options = D.runs.slice().reverse().map(r => `<option value="${esc(r.id)}">${esc(optionName(r))}</option>`).join('');
  $('#run').innerHTML = options || '<option value="">no runs yet</option>';
  $('#cmp').innerHTML = '<option value="">None</option>' + options;
  const multiple = D.runs.length > 1;
  $('.top a[href="#compare"]').hidden = !multiple;
  $('.runpick').hidden = !multiple;
  if (D.runs.length === 1) {
    $('#version').textContent = `tend ${newestRun().tend_name}`;
    $('#version').hidden = false;
  }
  const params = new URLSearchParams(location.search);
  select(runById(params.get('run')) || newestRun() || null, runById(params.get('compare')));
  $('#gen').textContent = ` · Built ${D.generated}.`;
  render();
  $('.top').hidden = false;
  addEventListener('hashchange', () => { render(); jump(); });
  jump();
  // The web fonts move everything once they load: go there again, unless the
  // reader has moved on.
  let still = true;
  ['wheel', 'touchstart', 'pointerdown', 'keydown'].forEach(x => addEventListener(x, () => { still = false; }, {once: true, passive: true}));
  document.fonts.ready.then(() => requestAnimationFrame(() => { if (still) jump(); }));
}).catch(err => {
  console.error(err);
  const message = 'Could not load the interactive viewer. <a href="">Try again</a>.';
  if ($('#app .matrix')) $('#gen').innerHTML = ' · ' + message;
  else $('#app').innerHTML = `<div class="wrap band"><p class="lead">${message}</p></div>`;
});
})();
