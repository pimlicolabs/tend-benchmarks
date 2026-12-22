{
const $ = s => document.querySelector(s);
const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'}[c]));
const TOOLS = ['tend', 'ansible', 'pyinfra'];
const NAME = {tend: 'tend', ansible: 'Ansible', pyinfra: 'pyinfra'};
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
let D = null, RUN = null;
// D.cases is the picked run's: the code, notes and scores as they were when it ran.
const ui = {tool: 'tend', view: 'v1'};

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
  const most = TOOLS.reduce((a, t) => escp.sum[t] > escp.sum[a] ? t : a, 'tend');
  const esc2 = most === 'tend' && escp.sum.tend > 0
    ? `, but falls back on shell commands where it lacks a resource: ${escp.sum.tend} escape hatches to Ansible's ${escp.sum.ansible} and pyinfra's ${escp.sum.pyinfra}` : '';
  if (fr && fp) {
    title = `tend deploys ${speedVs(fr, 'Ansible')} and ${speedVs(fp, 'pyinfra')}`;
    if (cfg) sub = `It ${cfg}${esc2}.`;
  } else if (cfg) {
    title = `tend ${cfg}`;
    if (esc2) sub = `It ${esc2.slice(6)}.`;
  }
  const lead = [`${cs.length} everyday server tasks, each written in all three tools by the rules on the Method page, applied to freshly rebuilt Ubuntu droplets and checked by the same scripts. Lines count v1 of the ${lines.n} cases. Times are sums of per-case medians, over the cases where every tool's step gave a correct result.`];
  if (!RUN) lead.push('No benchmark run has been recorded yet: the line counts come from the implementations in the repository.');

  const lanes = RUN && RUN.lanes ? Object.keys(RUN.lanes).length : 0;
  const env = RUN ? `${RUN.reps} repetition${RUN.reps === 1 ? '' : 's'} per case, tools rotated across ${lanes} lanes of ${RUN.environment.target_size} droplets in ${RUN.environment.region} · ${RUN.environment.image}${RUN.expected ? ` · ${RUN.completed}/${RUN.expected} scenarios completed` : ''} · run ${RUN.id}${reusedNote(RUN)}` : '';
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

  const head = `<tr><th rowspan="2">Case</th>${['Lines', 'First deploy', 'No-op', 'Edit (v2)', 'Checks'].map(h => `<th colspan="3" class="grp">${h}</th>`).join('')}</tr><tr>${Array(5).fill(TOOLS.map((t, i) => `<th class="n c-${t}${i === 0 ? ' grp' : ''}">${NAME[t]}</th>`).join('')).join('')}</tr>`;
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
  if (RUN && t === 'tend') return RUN.tend_name;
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

function diffBlock(text) {
  if (!text) return '<p class="note">v2 is identical to v1.</p>';
  return `<pre class="diff">${text.split('\n').map(l => {
    const cls = l.startsWith('@@') ? 'hunk' : (l.startsWith('+') && !l.startsWith('+++')) ? 'add' : (l.startsWith('-') && !l.startsWith('---')) ? 'del' : '';
    return cls ? `<span class="${cls}">${esc(l)}</span>` : esc(l);
  }).join('\n')}</pre>`;
}

function codeSection(c) {
  const tools = TOOLS.filter(t => c.tools[t]);
  if (!tools.length) return '';
  if (!c.tools[ui.tool]) ui.tool = tools[0];
  const x = c.tools[ui.tool];
  const s = x.static;
  let body;
  if (ui.view === 'diff') body = diffBlock(x.diff);
  else body = x.v1.map(f => `<div class="file"><div class="fh"><code>${esc(f.path)}</code><span>${esc(f.kind)} · ${(s.v1.files.find(y => y.path === f.path) || {}).lines ?? '–'} lines</span></div>${codeBlock(f.content)}</div>`).join('');
  return `<section class="band" id="code"><div class="wrap">
    <h2>The implementations</h2>
    <div class="tabs" role="tablist">${tools.map(t => `<button role="tab" data-tool="${t}" aria-selected="${t === ui.tool}">${NAME[t]} · ${st(c, t).v1.lines_total} lines</button>`).join('')}</div>
    <div class="tabs" role="tablist"><button role="tab" data-view="v1" aria-selected="${ui.view === 'v1'}">v1 files</button><button role="tab" data-view="diff" aria-selected="${ui.view === 'diff'}">Edit to v2 · ${num(s.v2_diff_lines)} lines</button></div>
    ${body}
  </div></section>`;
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
    return `<div class="step"><h3>${esc(STEP[s][0])}</h3><p>${esc(STEP[s][1])}${spread ? ` · range ${esc(spread)}` : ''}${ex ? ` · left out (wrong result): ${esc(ex)}` : ''}</p>${bars(vals, secs)}</div>`;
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
  </div></section>
  <section class="band"><div class="wrap two">
    <div><h2>Time per step</h2><div class="legend" style="margin:10px 0 16px">${TOOLS.map(t => `<span class="c-${t}">${NAME[t]}</span>`).join('')}</div><div class="steps">${steps || '<p class="note">No timings in this run.</p>'}</div></div>
    <div>
      <h2>What held</h2>
      <div class="scroll" style="margin-top:14px"><table><thead><tr><th></th>${TOOLS.map(t => `<th class="c-${t}">${NAME[t]}</th>`).join('')}</tr></thead><tbody>${propsRows || '<tr><td colspan="4" class="note">No results in this run.</td></tr>'}</tbody></table></div>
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

// tend's own numbers, one column per run, over the cases every run has a value for.
function acrossVersions() {
  const saved = RUN;
  const col = D.runs.map(r => {
    setRun(r);
    const cs = single(), by = f => Object.fromEntries(cs.map(c => [c.id, f(c)]));
    const out = {
      lines: by(c => sv(c, 'tend', 'lines')), escapes: by(c => sv(c, 'tend', 'escapes')),
      judge: by(c => c.tools.tend && c.tools.tend.judge ? c.tools.tend.judge.score : null),
      pass: by(c => (propScore(c.id, 'tend') || {}).pass),
    };
    ['apply_v1', 'noop_v1', 'apply_v2'].forEach(s => { out[s] = by(c => med(c.id, 'tend', s)); });
    return out;
  });
  setRun(saved);
  const row = (label, key, fmt, mean) => {
    const ids = Object.keys(col[0][key]).filter(id => col.every(x => x[key][id] != null));
    const v = col.map(x => ids.reduce((a, id) => a + x[key][id], 0) / (mean ? ids.length || 1 : 1));
    return `<tr><td>${label} <span class="note">· ${ids.length} cases</span></td>${v.map(x => `<td class="n">${ids.length ? fmt(x) : '–'}</td>`).join('')}</tr>`;
  };
  return `<h2 style="margin-top:32px">tend across versions</h2><p class="lead" style="margin:8px 0 14px">tend alone, each version with the configs written for it. Times are sums of per-case medians over the cases where every version gave a correct result.</p>
  <div class="scroll"><table><thead><tr><th></th>${D.runs.map(r => `<th class="n">${esc(optionName(r))}</th>`).join('')}</tr></thead><tbody>
  ${row('Lines of configuration', 'lines', num)}${row('Shell escape hatches', 'escapes', num)}${row('Declarative, judged (1–5, mean)', 'judge', x => x.toFixed(1), true)}${row('Checks passed', 'pass', num)}${row('First deploy', 'apply_v1', secs)}${row('No-op apply', 'noop_v1', secs)}${row('Apply an edit', 'apply_v2', secs)}
  </tbody></table></div>`;
}

function runsView() {
  if (!D.runs.length) return '<section class="band"><div class="wrap"><h1>Runs</h1><p class="lead" style="margin-top:12px">No runs yet. Start one with <code>./bench run</code>.</p></div></section>';
  const cs = single();
  const tot = r => {
    const saved = RUN; RUN = r;
    const f = totals((c, t) => med(c.id, t, 'apply_v1'), cs), n = totals((c, t) => med(c.id, t, 'noop_v1'), cs);
    RUN = saved;
    return {f, n};
  };
  const rows = D.runs.slice().reverse().map(r => {
    const x = tot(r);
    const v = t => r.tools && r.tools[t] ? r.tools[t].version : '–';
    return `<tr><td><a href="#overview" data-run="${esc(r.id)}">${esc(r.id)}</a></td><td>${esc(r.label || '')}${r.reused ? ` <span class="note">${esc(r.reused.tools.map(t => NAME[t]).join(', '))} from ${esc(r.reused.runs.join(', '))}</span>` : ''}</td><td><code>${esc((r.bench_commit || '').slice(0, 7))}${r.bench_dirty ? '+' : ''}</code></td><td>${esc(v('tend'))}</td><td>${esc(v('ansible'))}</td><td>${esc(v('pyinfra'))}</td><td class="n">${esc(r.reps)}</td>${TOOLS.map(t => `<td class="n">${secs(x.f.sum[t])}</td>`).join('')}${TOOLS.map(t => `<td class="n">${secs(x.n.sum[t])}</td>`).join('')}</tr>`;
  }).join('');
  const trend = D.runs.length > 1 ? acrossVersions() : '';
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
  else if (h === 'runs') html = runsView();
  else if (h === 'method') html = methodView();
  else if (h === 'code') return;
  else if (h.startsWith('case-')) html = caseView(h.slice(5));
  else html = overview();
  $('#app').innerHTML = html;
  document.querySelectorAll('nav a').forEach(a => {
    const k = a.getAttribute('href').slice(1);
    a.toggleAttribute('aria-current', k === h || (k === 'cases' && h.startsWith('case-')));
    if (a.hasAttribute('aria-current')) a.setAttribute('aria-current', 'page');
  });
}

function setRun(r) {
  RUN = r;
  D.cases = D.snapshots[r ? r.bench_commit : 'current'] || [];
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

function pickRun(id) {
  setRun(D.runs.find(r => r.id === id) || D.runs[D.runs.length - 1] || null);
  $('#run').value = RUN ? RUN.id : '';
}

// Only a choice the reader made is kept, so others get the newest run.
function keepRun() {
  try { if (RUN) localStorage.setItem('tend-bench-version', RUN.id); } catch (e) { /* storage unavailable */ }
}

$('#app').addEventListener('click', e => {
  const b = e.target.closest('button[data-tool],button[data-view]');
  if (b) {
    if (b.dataset.tool) ui.tool = b.dataset.tool;
    if (b.dataset.view) ui.view = b.dataset.view;
    const y = window.scrollY;
    render();
    window.scrollTo(0, y);
    return;
  }
  const a = e.target.closest('a[data-run]');
  if (a) { pickRun(a.dataset.run); keepRun(); }
});
$('#run').addEventListener('change', e => { pickRun(e.target.value); keepRun(); render(); });
addEventListener('hashchange', () => { render(); window.scrollTo(0, 0); });

fetch('data.json').then(r => r.json()).then(d => {
  D = d;
  $('#run').innerHTML = D.runs.length ? D.runs.slice().reverse().map(r => `<option value="${esc(r.id)}">${esc(optionName(r))}</option>`).join('') : '<option value="">no runs yet</option>';
  let saved = null;
  try { saved = localStorage.getItem('tend-bench-version'); } catch (e) { /* storage unavailable */ }
  pickRun(saved);
  $('#gen').textContent = `Built ${D.generated}.`;
  render();
}).catch(err => {
  $('#app').innerHTML = `<div class="wrap band"><p class="lead">Could not load data.json: ${esc(err.message)}. Serve the folder over http (python3 -m http.server).</p></div>`;
});
}
