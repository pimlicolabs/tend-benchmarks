{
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
  noop_v1: ['No-op apply', 'Apply v1 again: nothing to change'],
  check_clean: ['Clean check', 'Dry run on the converged host: should report nothing'],
  drift_check: ['Drift check', 'Dry run after hand edits on the host'],
  drift_fix: ['Drift repair', 'Apply v1 after the hand edits'],
  apply_v2: ['Change', 'Apply the edited config, v2, removals included'],
  noop_v2: ['No-op after the change', 'Apply v2 again'],
};
const PROP = {
  apply_v1: 'First deploy correct',
  idempotent_v1: 'Second apply changes nothing',
  check_fresh: 'Can preview a first deploy',
  clean_check_empty: 'Dry run on a converged host is empty',
  drift_detected: 'Dry run reports hand edits',
  drift_fixed: 'Apply undoes hand edits',
  apply_v2: 'Edit applied correctly, removals included',
  idempotent_v2: 'Apply after the edit changes nothing',
};
// SEL holds the runs picked in the header. RUN and D.cases are the first one's
// (the code, notes and scores as they were when it ran), with the second's
// tend added as 'tend2'.
let D = null, RUN = null, SEL = {run: null, cmp: null};
const ui = {view: 'v1'};

const secs = x => x == null ? '–' : x < 60 ? `${x < 10 ? x.toFixed(1) : Math.round(x)} s` : `${Math.floor(x / 60)} m ${String(Math.round(x % 60)).padStart(2, '0')} s`;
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

// The first sentence of a note, for lists that link to the full text.
function firstSentence(x) {
  const m = String(x || '').match(/^(.+?)(?:[.:;](?:\s|$)| — | \(e\.g\.)/);
  const t = m ? m[1] : String(x || '');
  return t.length > 160 ? t.slice(0, 157).replace(/\s+\S*$/, '') + '…' : t;
}

// Totals over the cases every tool has a value for, so no tool is summed over fewer cases.
function totals(get, cases) {
  const ok = cases.filter(c => TOOLS.every(t => get(c, t) != null));
  const sum = {};
  TOOLS.forEach(t => { sum[t] = ok.reduce((a, c) => a + get(c, t), 0); });
  return {sum, n: ok.length};
}

function bars(vals, fmt, lowerBetter = true) {
  const v = TOOLS.map(t => vals[t]).filter(x => x != null);
  const max = Math.max(...v, 1e-9);
  const best = v.length ? (lowerBetter ? Math.min(...v) : Math.max(...v)) : null;
  return TOOLS.map(t => {
    const x = vals[t];
    const w = x == null ? 0 : Math.max(1.5, 100 * x / max);
    return `<div class="row"><span class="lab">${NAME[t]}</span><div class="track"><div class="fill t-${t}" style="width:${w}%"></div></div><span class="val${x === best ? ' best' : ''}">${x == null ? '–' : esc(fmt(x))}</span></div>`;
  }).join('');
}

function ratio(a, b) {
  if (!a || !b) return null;
  return b / a;
}

function cmpPhrase(r, more, less) {
  if (r == null) return '';
  if (r >= 1.05) return `${r.toFixed(1)}× ${more}`;
  if (r <= 0.95) return `${(1 / r).toFixed(1)}× ${less}`;
  return 'about the same';
}

function propScore(id, t) {
  const r = res(id, t);
  if (!r) return null;
  const vals = Object.values(r.props);
  return {pass: vals.filter(v => v === 1).length, total: vals.length};
}

function yn(v) {
  if (v == null) return '<span class="note">–</span>';
  if (v === 1) return '<span class="yes">yes</span>';
  if (v === 0) return '<span class="no">no</span>';
  return `<span class="part">${Math.round(v * 100)}%</span>`;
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
function overview() {
  const cs = single();
  const lines = totals((c, t) => sv(c, t, 'lines'), cs);
  const edit = totals((c, t) => sv(c, t, 'v2_diff'), cs);
  const escp = totals((c, t) => sv(c, t, 'escapes'), cs);
  const rm = totals((c, t) => sv(c, t, 'removals'), cs);
  const units = totals((c, t) => sv(c, t, 'units'), cs);
  const T = step => totals((c, t) => med(c.id, t, step), cs);
  const first = T('apply_v1'), noop = T('noop_v1'), change = T('apply_v2'), check = T('drift_check');
  const fleetCase = D.cases.find(c => c.fleet_of);
  const fleet = {};
  if (fleetCase) TOOLS.forEach(t => { fleet[t] = med(fleetCase.id, t, 'apply_v1'); });
  const judged = totals((c, t) => c.tools[t] && c.tools[t].judge ? c.tools[t].judge.score : null, cs);
  const judgedMean = judged.n ? Object.fromEntries(TOOLS.map(t => [t, judged.sum[t] / judged.n])) : null;
  const props = {};
  TOOLS.forEach(t => {
    let p = 0, n = 0;
    cs.forEach(c => { const s = propScore(c.id, t); if (s) { p += s.pass; n += s.total; } });
    props[t] = n ? 100 * p / n : null;
  });

  const lr = ratio(lines.sum.tend, lines.sum.ansible), lp = ratio(lines.sum.tend, lines.sum.pyinfra);
  const fr = ratio(first.sum.tend, first.sum.ansible), fp = ratio(first.sum.tend, first.sum.pyinfra);
  // The headline compares tend with both tools, whichever way each comparison goes.
  const cfgVs = (r, who) => r == null ? '' : Math.abs(1 - 1 / r) < 0.03 ? `about as much config as ${who}`
    : r > 1 ? `${Math.round(100 * (1 - 1 / r))}% less config than ${who}` : `${Math.round(100 * (1 / r - 1))}% more config than ${who}`;
  const speedVs = (r, who) => r == null ? '' : r >= 1.05 ? `${r.toFixed(1)}× faster than ${who}`
    : r <= 0.95 ? `${(1 / r).toFixed(1)}× slower than ${who}` : `about as fast as ${who}`;
  // Lead with the measured speed when there is a run, then what it costs.
  let title = 'tend, Ansible and pyinfra on everyday server tasks', sub = '';
  const cfg = lr && lp ? `needs ${cfgVs(lr, 'Ansible')} and ${cfgVs(lp, 'pyinfra').replace(' config', '')}` : '';
  const most = BASE.reduce((a, t) => escp.sum[t] > escp.sum[a] ? t : a, 'tend');
  const esc2 = most === 'tend' && escp.sum.tend > 0
    ? `, but falls back on shell commands where it lacks a resource: ${escp.sum.tend} escape hatches to Ansible's ${escp.sum.ansible} and pyinfra's ${escp.sum.pyinfra}` : '';
  if (fr && fp) {
    title = `${NAME.tend} deploys ${speedVs(fr, 'Ansible')} and ${speedVs(fp, 'pyinfra')}`;
    if (cfg) sub = `It ${cfg}${esc2}.`;
  } else if (cfg) {
    title = `${NAME.tend} ${cfg}`;
    if (esc2) sub = `It ${esc2.slice(6)}.`;
  }
  const lead = [`${cs.length} everyday server tasks, each written in all three tools by the rules on the Method page, applied to freshly rebuilt Ubuntu droplets and checked by the same scripts. Lines count v1 of the ${lines.n} cases. Times are sums of per-case medians, over the cases where ${SEL.cmp ? 'every column has' : "every tool's step gave"} a correct result.`];
  if (!RUN) lead.push('No benchmark run has been recorded yet: the line counts come from the implementations in the repository.');

  const lanes = RUN && RUN.lanes ? Object.keys(RUN.lanes).length : 0;
  const env = RUN ? `${RUN.reps} repetition${RUN.reps === 1 ? '' : 's'} per case, tools rotated across ${lanes} lanes of ${RUN.environment.target_size} droplets in ${RUN.environment.region} · ${RUN.environment.image}${RUN.expected ? ` · ${RUN.completed}/${RUN.expected} scenarios completed` : ''} · run ${RUN.id}${reusedNote(RUN)}${SEL.cmp ? ` · ${NAME.tend2} from run ${SEL.cmp.id}` : ''}` : '';
  const metric = (label, note, vals, fmt, lower = true) => `<div class="metric"><h3>${label}<small>${esc(note)}</small></h3>${bars(vals, fmt, lower)}</div>`;

  const board = [
    metric('Lines of configuration', `v1, ${lines.n} cases`, lines.sum, num),
    metric('Steps to read', 'resources, tasks, operations', units.sum, num),
    metric('Lines changed for the edit', 'v1 → v2, removals included', edit.sum, num),
    metric('Shell escape hatches', 'exec, command/shell, server.shell', escp.sum, num),
    metric('Removal steps written', 'what v2 had to spell out', rm.sum, num),
    judgedMean && metric('<a href="#method">Declarative, judged</a>', `1–5, mean of ${judged.n} cases`, judgedMean, x => x.toFixed(1), false),
    RUN && metric('First deploy', `sum of medians, ${first.n} cases`, first.sum, secs),
    RUN && metric('No-op apply', `sum of medians, ${noop.n} cases`, noop.sum, secs),
    RUN && metric('Apply an edit', `v1 → v2, ${change.n} cases`, change.sum, secs),
    RUN && fleetCase && TOOLS.some(t => fleet[t] != null) && metric(esc(fleetCase.title), 'one first deploy, 3 hosts', fleet, secs),
    RUN && metric('Checks passed', 'idempotency, drift, removals', props, x => `${Math.round(x)}%`, false),
  ].filter(Boolean).join('');

  const head = `<tr><th rowspan="2">Case</th>${['Lines', 'First deploy', 'No-op', 'Edit (v2)', 'Checks'].map(h => `<th colspan="${TOOLS.length}" class="grp">${h}</th>`).join('')}</tr><tr>${Array(5).fill(TOOLS.map((t, i) => `<th class="n c-${t}${i === 0 ? ' grp' : ''}">${NAME[t]}</th>`).join('')).join('')}</tr>`;
  const cell = (vals, fmt, lower = true, why = {}) => {
    const v = TOOLS.map(t => vals[t]).filter(x => x != null);
    const best = v.length ? (lower ? Math.min(...v) : Math.max(...v)) : null;
    return TOOLS.map((t, i) => `<td class="n${i === 0 ? ' grp' : ''}${vals[t] != null && vals[t] === best && v.length > 1 ? ' best' : ''}">${vals[t] == null ? (why[t] ? `<span class="wrong" title="${esc(why[t])}">wrong</span>` : '–') : esc(fmt(vals[t]))}</td>`).join('');
  };
  // A step that ran but never gave a correct result has no median: say so.
  const stepCell = (c, step) => cell(per(t => med(c.id, t, step)), secs, true,
    per(t => { const r = res(c.id, t), x = r && r.steps[step]; return x && x.median == null && x.excluded ? 'every run of this step gave a wrong result or failed' : ''; }));
  const per = f => Object.fromEntries(TOOLS.map(t => [t, f(t)]));
  const rows = D.cases.map(c => {
    const ls = per(t => c.fleet_of ? null : sv(c, t, 'lines'));
    const ps = per(t => { const s = propScore(c.id, t); return s ? s.pass : null; });
    const tot = TOOLS.map(t => propScore(c.id, t)).find(Boolean);
    return `<tr><td><a href="#case-${esc(c.id)}">${esc(c.title || c.id)}</a></td>${cell(ls, num)}${stepCell(c, 'apply_v1')}${stepCell(c, 'noop_v1')}${stepCell(c, 'apply_v2')}${cell(ps, x => tot ? `${x}/${tot.total}` : x, false)}</tr>`;
  }).join('');

  const gaps = TOOLS.map(t => {
    const g = [];
    cs.forEach(c => (c.tools[t] && c.tools[t].notes && c.tools[t].notes.gaps || []).forEach(x => g.push({...x, c})));
    if (!g.length) return '';
    return `<div><h3 class="c-${t}">${NAME[t]} <span class="note">· ${g.length}</span></h3><ul class="plain">${g.map(x => `<li>${esc(firstSentence(x.missing))} <a href="#case-${esc(x.c.id)}">${esc(x.c.id)}</a></li>`).join('')}</ul></div>`;
  }).join('');

  return `
  <section class="band"><div class="wrap hero">
    <div>
      <h1>${esc(title)}</h1>
      ${sub ? `<p class="sub">${esc(sub)}</p>` : ''}
      ${lead.map(p => `<p class="lead" style="margin-top:12px">${esc(p)}</p>`).join('')}
      <p class="meta">${esc(env)}</p>
      <div class="legend" style="margin-top:18px">${TOOLS.map(t => `<span class="c-${t}">${NAME[t]} ${esc(versionOf(t))}</span>`).join('')}</div>
      <p style="margin-top:18px"><a href="#configs">See the configs side by side</a></p>
    </div>
    <div class="board">${board}</div>
  </div></section>
  <section class="band"><div class="wrap">
    <h2>Every case</h2>
    <p class="lead" style="margin:8px 0 16px">Median seconds over the run's repetitions; the best value in each group is bold. Checks are the properties each scenario tests (correctness, idempotency, preview, drift, removals), counted when they held in every repetition.</p>
    <div class="scroll"><table class="matrix"><thead>${head}</thead><tbody>${rows}</tbody></table></div>
  </div></section>
  <section class="band"><div class="wrap">
    <h2>Building blocks the tools lacked</h2>
    <p class="lead" style="margin:8px 0 16px">Reported by the implementations: where the tool had no resource, module or operation for the job. Each case's page says what replaced it.</p>
    <div class="two">${gaps || '<p class="note">No gaps recorded yet.</p>'}</div>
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
  return `<section class="band"><div class="wrap"><h1>Cases</h1><p class="lead" style="margin:12px 0 22px">Each case is a v1 config, an edit to v2 that always removes something, and hand edits on the host to see whether the tool notices and repairs them. The same <code>verify.sh</code> checks every tool's result.</p><div class="cards">${cards}</div></div></section>`;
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
function columns(c, view = 'v1') {
  return `<div class="cols">${TOOLS.filter(t => c.tools[t]).map(t => {
    const x = c.tools[t], s = x.static;
    const size = view === 'diff' ? `${plural(s.v2_diff_lines, 'line')} changed` : `${plural(s.v1.lines_total, 'line')} · ${plural(s.v1.units, UNIT[t])}`;
    const body = view === 'diff' ? diffBlock(x.diff)
      : x.v1.map(f => fileBlock(f, (s.v1.files.find(y => y.path === f.path) || {}).lines)).join('');
    return `<div class="col"><div class="colhead"><h3 class="c-${t}">${esc(NAME[t])}</h3><span>${size}</span></div>${body}</div>`;
  }).join('')}</div>`;
}

const hasCode = c => TOOLS.some(t => c.tools[t]);

// Which tools' files differ between two snapshots of a case.
const code = (c, t) => c && c.tools[t] ? JSON.stringify([c.tools[t].v1, c.tools[t].diff]) : '';
const changedTools = (a, b) => BASE.filter(t => code(a, t) !== code(b, t));
const newestRun = () => D.runs[D.runs.length - 1];
const namesOf = tools => tools.map(t => t === 'tend' ? 'tend' : NAME[t]).join(', ').replace(/, ([^,]*)$/, ' and $1');

// The cases for the Configs page. When cases/ has changed since the newest
// run, D.snapshots.current has them as they are now, and they stand in for
// that run's. changed names the tools whose files are not the ones measured.
function configCases() {
  const now = D.snapshots.current, newest = newestRun();
  if (!now || !newest || (SEL.run !== newest && SEL.cmp !== newest)) return {cases: D.cases, changed: []};
  const by = cs => Object.fromEntries(cs.map(c => [c.id, c]));
  const measured = by(casesOf(newest)), shown = by(D.cases), current = by(now);
  const tools = new Set(now.flatMap(c => changedTools(c, measured[c.id])));
  if (SEL.run === newest) {
    const tend2 = c => shown[c.id] && shown[c.id].tools.tend2;
    return {cases: now.map(c => ({...c, tools: {...c.tools, tend2: tend2(c)}})), changed: BASE.filter(t => tools.has(t))};
  }
  return {
    cases: D.cases.map(c => current[c.id] ? {...c, tools: {...c.tools, tend2: current[c.id].tools.tend}} : c),
    changed: tools.has('tend') ? ['tend'] : [],
  };
}

function codeSection(c) {
  if (!hasCode(c)) return '';
  const now = SEL.run === newestRun() && (D.snapshots.current || []).find(x => x.id === c.id);
  const changed = now ? changedTools(c, now) : [];
  return `<section class="band" id="code"><div class="wrap wide">
    <h2>The implementations</h2>
    ${changed.length ? `<p class="note" style="margin-top:8px">These are the files that were benchmarked. Changed since: the ${esc(namesOf(changed))} config. <a href="#configs-${esc(c.id)}">See the current files</a>.</p>` : ''}
    <div class="tabs" role="tablist"><button role="tab" data-view="v1" aria-selected="${ui.view === 'v1'}">v1</button><button role="tab" data-view="diff" aria-selected="${ui.view === 'diff'}">Edit to v2</button></div>
    ${columns(c, ui.view)}
  </div></section>`;
}

// From the most basic case to the most complex: by the lines all three tools
// need for it together, then by their steps.
function bySize(cases) {
  const sum = (c, key) => BASE.reduce((n, t) => n + (c.tools[t] ? st(c, t).v1[key] : 0), 0);
  return cases.slice().sort((a, b) => sum(a, 'lines_total') - sum(b, 'lines_total') || sum(a, 'units') - sum(b, 'units'));
}

function configsView() {
  const {cases, changed} = configCases();
  const cs = bySize(cases.filter(hasCode));
  return `<section class="band"><div class="wrap wide">
    <h1>Configs side by side</h1>
    <p class="lead" style="margin:12px 0 18px">The v1 config of every case in each tool: what a first deploy applies. The cases go from the most basic to the most complex, by the lines the three tools need together. Line counts leave out blank lines and comments.</p>
    ${changed.length ? `<p class="notyet"><strong>Not benchmarked yet.</strong> The ${esc(namesOf(changed))} configs below are the current ones, changed since the run of ${esc(newestRun().tend_name)}. The numbers on the other pages were measured with the files before the change, which each case's page still shows.</p>` : ''}
    <nav class="jump" aria-label="Cases">${cs.map(c => `<a href="#configs-${esc(c.id)}">${esc(c.title || c.id)}</a>`).join('')}</nav>
  </div></section>
  ${cs.map(c => `<section class="band" id="configs-${esc(c.id)}"><div class="wrap wide">
    <h2>${esc(c.title || c.id)}</h2>
    <p class="lead" style="margin:8px 0 16px">${esc(c.summary || '')} <a href="#case-${esc(c.id)}">Timings, notes and the edit to v2</a></p>
    ${columns(c)}
  </div></section>`).join('')}`;
}

// A fleet case with roles: its hosts, and what the edit does to them.
function fleetLine(f) {
  const role = Object.fromEntries(f.v2.map(h => [h.name, h.role]));
  const moved = f.v1.filter(h => role[h.name] !== h.role).map(h => `${h.name} becomes ${role[h.name]}`);
  return `Runs on ${f.v1.length} hosts, which each tool reads from the same hosts.json: ${f.v1.map(h => `${h.name} (${h.role})`).join(', ')}. Every step is one command of the tool for all of them, checked on each host.${moved.length ? ` In v2 ${moved.join(', ')}.` : ''}`;
}

function caseView(id) {
  const c = D.cases.find(x => x.id === id);
  if (!c) return `<section class="band"><div class="wrap"><h1>No case “${esc(id)}”</h1></div></section>`;
  const impl = c.fleet_of ? D.cases.find(x => x.id === c.fleet_of) : c;
  const steps = (c.fleet_of ? ['apply_v1', 'noop_v1'] : D.steps).map(s => {
    const vals = Object.fromEntries(TOOLS.map(t => [t, med(c.id, t, s)]));
    if (TOOLS.every(t => vals[t] == null)) return '';
    const spread = TOOLS.map(t => { const r = res(c.id, t); const v = r && r.steps[s]; return v && v.n > 1 ? `${NAME[t]} ${secs(v.min)}–${secs(v.max)}` : ''; }).filter(Boolean).join(' · ');
    const ex = TOOLS.map(t => { const r = res(c.id, t); const v = r && r.steps[s]; return v && v.excluded ? `${NAME[t]} ${v.excluded}` : ''; }).filter(Boolean).join(', ');
    return `<div class="step"><h3>${esc(STEP[s][0])}</h3><p>${esc(STEP[s][1])}${c.fleet ? ` · all ${c.fleet.v1.length} hosts in one command` : ''}${spread ? ` · range ${esc(spread)}` : ''}${ex ? ` · left out (wrong result): ${esc(ex)}` : ''}</p>${bars(vals, secs)}</div>`;
  }).join('');

  const propsRows = Object.keys(PROP).filter(p => TOOLS.some(t => res(c.id, t) && res(c.id, t).props[p] != null))
    .map(p => `<tr><td>${esc(PROP[p])}</td>${TOOLS.map(t => `<td>${yn(res(c.id, t) ? res(c.id, t).props[p] : null)}</td>`).join('')}</tr>`).join('');
  const statRows = impl && !c.fleet_of ? [
    ['Lines (code + templates)', t => st(c, t).v1.lines_total],
    ['  code', t => st(c, t).v1.lines.code],
    ['  templates', t => st(c, t).v1.lines.template],
    ['Static files copied as is', t => st(c, t).v1.lines.asset],
    ['Characters (no whitespace)', t => st(c, t).v1.chars],
    ['Resources / tasks / operations', t => st(c, t).v1.units],
    ['Shell escape hatches', t => st(c, t).v1.escapes],
    ['Lines changed for v2', t => st(c, t).v2_diff_lines],
    ['Removal steps added for v2', t => st(c, t).removal_steps_added],
  ].map(([l, f]) => `<tr><td>${esc(l)}</td>${TOOLS.map(t => `<td class="n">${c.tools[t] ? num(f(t)) : '–'}</td>`).join('')}</tr>`).join('') : '';

  const failures = TOOLS.map(t => { const r = res(c.id, t); return r && (r.verify_failures.length || r.errors.length) ? `<li class="c-${t}"><strong>${NAME[t]}</strong>: ${r.verify_failures.map(esc).join('; ')} ${r.errors.length ? esc(r.errors.length + ' scenario error(s)') : ''}</li>` : ''; }).join('');

  const notes = TOOLS.filter(t => c.tools[t] && (c.tools[t].notes || c.tools[t].judge)).map(t => {
    const n = c.tools[t].notes || {}, j = c.tools[t].judge;
    return `<div><h3 class="c-${t}">${NAME[t]}</h3>
      ${j ? `<p style="margin:8px 0"><strong>Declarative: ${esc(j.score)}/5.</strong> ${esc(j.rationale)}</p>` : ''}
      ${(n.gaps || []).length ? `<p class="note" style="margin-top:8px">Missing building blocks</p><ul class="plain">${n.gaps.map(g => `<li><strong>${esc(g.missing)}</strong> — ${esc(g.workaround)}</li>`).join('')}</ul>` : ''}
      ${(n.limitations || []).length ? `<p class="note" style="margin-top:8px">Limitations</p><ul class="plain">${n.limitations.map(x => `<li>${esc(x)}</li>`).join('')}</ul>` : ''}
      ${n.notes ? `<details class="inline"><summary>Implementer's notes, written before the fairness review${n.attempts != null ? ` · ${esc(n.attempts)} attempts to a passing scenario` : ''}</summary><p style="font-size:14px;white-space:pre-line">${esc(n.notes)}</p></details>` : ''}
      ${(n.review || []).length ? `<p class="note" style="margin-top:8px">Fairness review (changes listed here are in the code shown)</p><ul class="plain">${n.review.map(x => `<li>${esc(x)}</li>`).join('')}</ul>` : ''}
    </div>`;
  }).join('');

  return `
  <section class="band"><div class="wrap">
    <p class="note"><a href="#cases">Cases</a></p>
    <h1 style="margin-top:8px">${esc(c.title || c.id)}</h1>
    <p class="lead" style="margin-top:12px">${esc(c.summary || '')}</p>
    <div class="tags">${(c.tags || []).map(x => `<span>${esc(x)}</span>`).join('')}</div>
    ${c.fleet_of ? `<p class="lead" style="margin-top:12px">Runs the <a href="#case-${esc(c.fleet_of)}">${esc(c.fleet_of)}</a> implementations against 3 hosts at once.</p>` : ''}
    ${c.fleet ? `<p class="lead" style="margin-top:12px">${esc(fleetLine(c.fleet))}</p>` : ''}
  </div></section>
  <section class="band"><div class="wrap two">
    <div><h2>Time per step</h2><div class="legend" style="margin:10px 0 16px">${TOOLS.map(t => `<span class="c-${t}">${NAME[t]}</span>`).join('')}</div><div class="steps">${steps || '<p class="note">No timings in this run.</p>'}</div></div>
    <div>
      <h2>What held</h2>
      <div class="scroll" style="margin-top:14px"><table><thead><tr><th></th>${TOOLS.map(t => `<th class="c-${t}">${NAME[t]}</th>`).join('')}</tr></thead><tbody>${propsRows || '<tr><td colspan="${TOOLS.length + 1}" class="note">No results in this run.</td></tr>'}</tbody></table></div>
      ${failures ? `<p class="note" style="margin-top:12px">Checks that failed</p><ul class="plain">${failures}</ul>` : ''}
      ${statRows ? `<h2 style="margin-top:28px">The code</h2><div class="scroll" style="margin-top:14px"><table><thead><tr><th></th>${TOOLS.map(t => `<th class="n c-${t}">${NAME[t]}</th>`).join('')}</tr></thead><tbody>${statRows}</tbody></table></div>` : ''}
    </div>
  </div></section>
  ${notes ? `<section class="band"><div class="wrap"><h2>Notes</h2><div class="two" style="margin-top:16px">${notes}</div></div></section>` : ''}
  ${c.fleet_of ? '' : codeSection(c)}
  <section class="band"><div class="wrap">
    <details open><summary>Specification</summary>${md(c.spec)}</details>
    ${c.verify ? `<details><summary>verify.sh</summary>${codeBlock(c.verify)}</details>` : ''}
    ${c.drift ? `<details><summary>drift.sh</summary>${codeBlock(c.drift)}</details>` : ''}
  </div></section>`;
}

// What the version tables show of tend: label, how to read it from a case, its
// format, and whether more is better.
const VSTATS = [
  ['lines', 'Lines of configuration', c => sv(c, 'tend', 'lines'), num],
  ['units', 'Steps to read', c => sv(c, 'tend', 'units'), num],
  ['v2_diff', 'Lines changed for the edit', c => sv(c, 'tend', 'v2_diff'), num],
  ['escapes', 'Shell escape hatches', c => sv(c, 'tend', 'escapes'), num],
  ['judge', 'Declarative, judged (1–5, mean)', c => c.tools.tend && c.tools.tend.judge ? c.tools.tend.judge.score : null, x => x.toFixed(1), true],
  ['pass', 'Checks passed', c => (propScore(c.id, 'tend') || {}).pass, num, true],
  ...Object.keys(STEP).map(s => [s, STEP[s][0], c => med(c.id, 'tend', s), secs]),
].map(([key, label, get, fmt, more]) => ({key, label, get, fmt, more: !!more, time: key in STEP, mean: key === 'judge'}));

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
  return {n: ids.length, v: cols.map(x => ids.length ? ids.reduce((a, id) => a + x[part][m.key][id], 0) / (m.mean ? ids.length : 1) : null)};
}

function acrossVersions() {
  const cols = D.runs.map(versionStats);
  const row = m => {
    const x = across(cols, m);
    return `<tr><td>${esc(m.label)} <span class="note">· ${x.n} cases</span></td>${x.v.map(v => `<td class="n">${v == null ? '–' : esc(m.fmt(v))}</td>`).join('')}</tr>`;
  };
  return `<h2 style="margin-top:32px">tend across versions</h2><p class="lead" style="margin:8px 0 14px">tend alone, each version with the configs written for it. Times are sums of per-case medians over the cases where every version gave a correct result.</p>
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
    : m.mean ? signed(b - a, x => x.toFixed(1))
    : signed(b - a) + (pct == null ? '' : ` (${signed(Math.round(100 * pct))}%)`);
  return `<span class="${b > a === m.more ? 'yes' : 'no'}">${text}</span>`;
}

// One case, before and after. A time counts as changed only when the
// repetitions of the two runs do not overlap.
function caseChange(m, id, A, B) {
  const part = A.single[m.key] && id in A.single[m.key] || B.single[m.key] && id in B.single[m.key] ? 'single' : 'fleet';
  const val = X => ((X[part] || {})[m.key] || {})[id];
  const a = val(A), b = val(B), sa = A.step[id] && A.step[id][m.key], sb = B.step[id] && B.step[id][m.key];
  const show = (v, s) => v != null ? esc(m.fmt(v)) : s && s.excluded ? 'wrong' : '–';
  const ta = show(a, sa), tb = show(b, sb);
  if (ta === tb) return `<td class="n"><span class="note">${ta}</span></td>`;
  let cls = 'note';
  if (a == null || b == null) cls = tb === 'wrong' ? 'no' : ta === 'wrong' ? 'yes' : 'note';
  else if (!m.time || sa.max < sb.min || sb.max < sa.min) cls = b > a === m.more ? 'yes' : 'no';
  return `<td class="n"><span class="note">${ta} →</span> <span class="${cls}">${tb}</span></td>`;
}

function compareView() {
  if (D.runs.length < 2) return '<section class="band"><div class="wrap"><h1>Compare tend versions</h1><p class="lead" style="margin-top:12px">Only one version has been benchmarked so far.</p></div></section>';
  // always from the earlier run to the later one, whichever is picked first
  const [ra, rb] = [SEL.run, SEL.cmp].sort((x, y) => D.runs.indexOf(x) - D.runs.indexOf(y));
  const A = versionStats(ra), B = versionStats(rb);
  const M = Object.fromEntries(VSTATS.map(m => [m.key, m]));
  const tot = key => across([A, B], M[key]).v;
  const fewer = (key, what) => { const [a, b] = tot(key); return a == null || a === b ? '' : `${Math.abs(b - a)} ${b < a ? 'fewer' : 'more'} ${what}`; };
  const [fa, fb] = tot('apply_v1');
  const speed = !fa || !fb ? '' : isNoise(fb / fa - 1) ? 'first deploys take about as long' : `first deploys take ${Math.round(100 * Math.abs(fb / fa - 1))}% ${fb < fa ? 'less' : 'more'} time`;
  const said = [fewer('escapes', 'shell escape hatches'), fewer('lines', 'lines of configuration'), speed].filter(Boolean).join(', ');
  const row = (m, part, label) => {
    const x = across([A, B], m, part);
    return x.n ? `<tr><td>${esc(label || m.label)}${part === 'fleet' || x.n === cases ? '' : ` <span class="note">· ${x.n} of ${cases} cases</span>`}</td>${x.v.map(v => `<td class="n">${esc(m.fmt(v))}</td>`).join('')}<td class="n">${change(m, ...x.v)}</td></tr>` : '';
  };
  const fleetCase = D.cases.find(c => c.fleet_of), cases = single().length;
  const head = `<thead><tr><th></th><th class="n">${esc(shortName(ra, rb))}</th><th class="n">${esc(shortName(rb, ra))}</th><th class="n">Change</th></tr></thead>`;
  const per = ['lines', 'escapes', 'judge', 'pass', 'apply_v1', 'noop_v1', 'apply_v2'].map(k => M[k]);
  const short = {lines: 'Lines', escapes: 'Escape hatches', judge: 'Judged', pass: 'Checks', apply_v1: 'First deploy', noop_v1: 'No-op', apply_v2: 'Edit (v2)'};
  const fmtCase = m => m.key === 'judge' ? {...m, fmt: num} : m;
  return `<section class="band"><div class="wrap">
    <h1>tend ${esc(shortName(ra, rb))} → ${esc(shortName(rb, ra))}</h1>
    ${said ? `<p class="sub" style="margin-top:14px">${esc(said[0].toUpperCase() + said.slice(1))}.</p>` : ''}
    <p class="lead" style="margin-top:12px">Each version with the configs written for it. The two selects in the header choose the versions; the other pages show both next to Ansible and pyinfra.</p>
  </div></section>
  <section class="band"><div class="wrap two">
    <div><h2>The configs</h2><div class="scroll" style="margin-top:14px"><table>${head}<tbody>${VSTATS.filter(m => !m.time).map(m => row(m, 'single')).join('')}</tbody></table></div></div>
    <div><h2>The times</h2><div class="scroll" style="margin-top:14px"><table>${head}<tbody>${VSTATS.filter(m => m.time).map(m => row(m, 'single')).join('')}${fleetCase ? row(M.apply_v1, 'fleet', fleetCase.title) : ''}</tbody></table></div>
    <p class="note" style="margin-top:10px">Sums of per-case medians, over the cases where both versions gave a correct result. The same tool's totals differ by up to 9% from one run to the next, so a change under 10% is grey: it may be noise.</p></div>
  </div></section>
  <section class="band"><div class="wrap">
    <h2>Every case</h2>
    <p class="lead" style="margin:8px 0 16px">Green is better, red is worse. A time is coloured only when the two versions' repetitions do not overlap; with ${esc(Math.min(ra.reps, rb.reps))} repetitions that is a hint, not proof. “Wrong” is a step that never gave a correct result.</p>
    <div class="scroll"><table class="matrix"><thead><tr><th>Case</th>${per.map(m => `<th class="n">${short[m.key]}</th>`).join('')}</tr></thead><tbody>${D.cases.map(c => `<tr><td><a href="#case-${esc(c.id)}">${esc(c.title || c.id)}</a></td>${per.map(m => caseChange(fmtCase(m), c.id, A, B)).join('')}</tr>`).join('')}</tbody></table></div>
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
    return `<tr><td><a href="#overview" data-run="${esc(r.id)}">${esc(r.id)}</a></td><td>${esc(r.label || '')}${r.reused ? ` <span class="note">${esc(r.reused.tools.map(t => NAME[t]).join(', '))} from ${esc(r.reused.runs.join(', '))}</span>` : ''}</td><td><code>${esc((r.bench_commit || '').slice(0, 7))}${r.bench_dirty ? '+' : ''}</code></td><td>${esc(v('tend'))}</td><td>${esc(v('ansible'))}</td><td>${esc(v('pyinfra'))}</td><td class="n">${esc(r.reps)}</td>${TOOLS.map(t => `<td class="n">${secs(x.f.sum[t])}</td>`).join('')}${TOOLS.map(t => `<td class="n">${secs(x.n.sum[t])}</td>`).join('')}</tr>`;
  }).join('');
  const trend = D.runs.length > 2 ? acrossVersions()
    : D.runs.length > 1 ? '<p style="margin-top:20px"><a href="#compare">Compare the two tend versions</a></p>' : '';
  return `<section class="band"><div class="wrap"><h1>Runs</h1><p class="lead" style="margin:12px 0 20px">Every recorded run. Pick a tend version in the header to show its run everywhere: the measurements, and the code, notes and scores as they were when it ran. To benchmark a new tend version: <code>./bench run --tend-ref &lt;ref&gt; --label &lt;name&gt;</code>, then <code>./bench site</code>. Bench is the commit of the cases and implementations each run used (+ when it had uncommitted changes): the tools' times are comparable between runs when it matches.</p>
  <div class="scroll"><table><thead><tr><th>Run</th><th>Label</th><th title="commit of this repository: cases and implementations">Bench</th><th>tend</th><th>Ansible</th><th>pyinfra</th><th class="n">Reps</th>${TOOLS.map(t => `<th class="n c-${t}">First deploy ${NAME[t]}</th>`).join('')}${TOOLS.map(t => `<th class="n c-${t}">No-op ${NAME[t]}</th>`).join('')}</tr></thead><tbody>${rows}</tbody></table></div>${trend}</div></section>`;
}

function methodView() {
  return `<section class="band"><div class="wrap">${md(D.method)}</div></section>`;
}

function render() {
  const h = decodeURIComponent(location.hash.slice(1)) || 'overview';
  let html;
  if (h === 'overview') html = overview();
  else if (h === 'cases') html = casesView();
  else if (h === 'configs' || h.startsWith('configs-')) html = configsView();
  else if (h === 'compare') { if (!SEL.cmp) select(SEL.run, otherRun(SEL.run)); html = compareView(); }
  else if (h === 'runs') html = withRun(SEL.run, null, runsView);
  else if (h === 'method') html = methodView();
  else if (h === 'code') return;
  else if (h.startsWith('case-')) html = caseView(h.slice(5));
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

// "20261218-1537-initial" was measured on 2026-12-18.
function reusedNote(r) {
  if (!r.reused) return '';
  const day = id => id.replace(/^(\d{4})(\d\d)(\d\d).*/, '$1-$2-$3');
  return ` · ${r.reused.tools.map(t => NAME[t]).join(' and ')} measured on ${r.reused.runs.map(day).join(', ')}, with the same configs and versions`;
}

// A version benchmarked more than once is told apart by the run's label.
function optionName(r) {
  const twice = D.runs.filter(x => x.tend_name === r.tend_name).length > 1;
  return r.tend_name + (twice ? ` · ${r.label || r.id}` : '');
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

// Only a choice the reader made is kept, so others get the newest run.
function keepRun() {
  try {
    if (SEL.run) localStorage.setItem('tend-bench-version', SEL.run.id);
    localStorage.setItem('tend-bench-compare', SEL.cmp ? SEL.cmp.id : '');
  } catch (e) { /* storage unavailable */ }
}

$('#app').addEventListener('click', e => {
  const b = e.target.closest('button[data-view]');
  if (b) {
    ui.view = b.dataset.view;
    const y = window.scrollY;
    render();
    window.scrollTo(0, y);
    return;
  }
  const a = e.target.closest('a[data-run]');
  if (a) { pickRun(a.dataset.run); keepRun(); }
});
$('#run').addEventListener('change', e => { pickRun(e.target.value); keepRun(); render(); });
$('#cmp').addEventListener('change', e => {
  pickCompare(e.target.value);
  keepRun();
  // the Compare page needs two versions
  if (!SEL.cmp && location.hash === '#compare') location.hash = 'overview'; else render();
});
// To the case the address names, or to the top.
function jump() {
  const at = location.hash.startsWith('#configs-') && document.getElementById(decodeURIComponent(location.hash.slice(1)));
  if (at) at.scrollIntoView(); else window.scrollTo(0, 0);
}
addEventListener('hashchange', () => { render(); jump(); });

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
  $('#cmp').innerHTML = '<option value="">nothing</option>' + options;
  $('#cmp').disabled = D.runs.length < 2;
  let run = null, cmp = null;
  try { run = localStorage.getItem('tend-bench-version'); cmp = localStorage.getItem('tend-bench-compare'); } catch (e) { /* storage unavailable */ }
  select(runById(run) || D.runs[D.runs.length - 1] || null, runById(cmp));
  $('#gen').textContent = `Built ${D.generated}.`;
  render();
  jump();
  // The web fonts move everything once they load: go there again, unless the
  // reader has moved on.
  let still = true;
  ['wheel', 'touchstart', 'pointerdown', 'keydown'].forEach(x => addEventListener(x, () => { still = false; }, {once: true, passive: true}));
  document.fonts.ready.then(() => requestAnimationFrame(() => { if (still) jump(); }));
}).catch(err => {
  $('#app').innerHTML = `<div class="wrap band"><p class="lead">Could not load data.json: ${esc(err.message)}. Serve the folder over http (python3 -m http.server).</p></div>`;
});
}
