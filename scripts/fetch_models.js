// Builds data/us_models.json: every US car model with the model years it was sold, from
// "us-car-models-data" by abhionlyone (CC BY 4.0, https://github.com/abhionlyone/us-car-models-data).
// Run: node scripts/fetch_models.js
const fs = require("fs");
const path = require("path");

const BASE = "https://raw.githubusercontent.com/abhionlyone/us-car-models-data/master/";
const FIRST = 1992;

function parseCSV(text) {
  const rows = [];
  for (const line of text.split(/\r?\n/).slice(1)) {
    if (!line.trim()) continue;
    const cells = [];
    let cur = "", q = false;
    for (let i = 0; i < line.length; i++) {
      const c = line[i];
      if (q) {
        if (c === '"' && line[i + 1] === '"') { cur += '"'; i++; }
        else if (c === '"') q = false;
        else cur += c;
      } else if (c === '"') q = true;
      else if (c === ",") { cells.push(cur); cur = ""; }
      else cur += c;
    }
    cells.push(cur);
    rows.push(cells);
  }
  return rows;
}

async function main() {
  const models = new Map();
  let year = FIRST;
  for (; ; year++) {
    const r = await fetch(`${BASE}${year}.csv`);
    if (r.status === 404) break;
    if (!r.ok) throw new Error(`${year}.csv: HTTP ${r.status}`);
    for (const [y, make, model, bodies] of parseCSV(await r.text())) {
      if (!make || !model) continue;
      const key = (make + "|" + model).toLowerCase();
      if (!models.has(key)) models.set(key, { make: make.trim(), model: model.trim(), years: new Set(), bodies: new Set() });
      const m = models.get(key);
      m.years.add(Number(y) || year);
      for (const b of String(bodies || "").replace(/[\[\]"]/g, "").split(",")) if (b.trim()) m.bodies.add(b.trim());
    }
  }
  const out = [...models.values()]
    .map((m) => ({ make: m.make, model: m.model, years: [...m.years].sort((a, b) => a - b), body: [...m.bodies][0] || "" }))
    .sort((a, b) => (a.make + a.model).localeCompare(b.make + b.model));
  const file = path.join(__dirname, "..", "data", "us_models.json");
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, JSON.stringify({
    source: "us-car-models-data by abhionlyone (CC BY 4.0)",
    years: [FIRST, year - 1],
    models: out,
  }));
  console.log(`saved ${out.length} models, ${FIRST}-${year - 1}, to ${file}`);
}
main().catch((e) => { console.error(e); process.exit(1); });
