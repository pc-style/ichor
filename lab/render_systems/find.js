// find.js PROCESS NAME [WINDOW]: the middle of the first element whose title, description or value is NAME, as "X Y".
// Only one that is inside its window counts.
// With ALL as the name, every element with its role and words.
function run(argv) {
  const p = Application('System Events').processes.byName(argv[0]);
  const all = argv[1] === 'ALL', out = [];
  let frame;
  const get = (e, k) => { try { const v = e[k](); return v === null ? '' : String(v) } catch (_) { return '' } };
  const walk = (e, depth) => {
    const words = [get(e, 'title'), get(e, 'description'), get(e, 'value')];
    if (all) out.push(get(e, 'role') + ' ' + words.filter(w => w).join(' / '));
    else if (words.includes(argv[1])) {
      const at = e.position(), size = e.size(), x = Math.round(at[0] + size[0] / 2), y = Math.round(at[1] + size[1] / 2);
      if (x > frame[0] && y > frame[1] + 28 && x < frame[0] + frame[2] && y < frame[1] + frame[3]) return x + ' ' + y;
    }
    // By number: `uiElements()` names them by title, and then all buttons with one title are the first one.
    let n = 0;
    try { n = e.uiElements.length } catch (_) {}
    if (depth < 12) for (let i = 0; i < n; i++) { const r = walk(e.uiElements[i], depth + 1); if (r) return r }
    return null;
  };
  const from = argv[2] === undefined ? p.windows() : [p.windows[Number(argv[2])]];
  for (const w of from) { frame = [...w.position(), ...w.size()]; const r = walk(w, 0); if (r) return r }
  return all ? out.join('\n') : 'NONE';
}
