// Precte z verejne stranky tomato.gg/wnx tabulku "WN8 Expected Values" (po patrech) a ulozi ji jako JSON.
// Pouziti: node wn8-tomato.js vystup.json
const { chromium } = require('playwright');
const fs = require('fs');
const out = process.argv[2] || 'wn8-tomato-raw.json';
const cislo = s => Number(String(s).replace(/[%\s,]/g, ''));

async function patro(browser, t) {
  const p = await browser.newPage({ viewport: { width: 1400, height: 900 } });
  p.setDefaultTimeout(20000);
  try {
    await p.goto('https://tomato.gg/wnx/', { waitUntil: 'domcontentloaded', timeout: 45000 });
    await p.waitForSelector('table tbody tr', { timeout: 30000 });
    await p.getByText('WN8 Expected Values', { exact: true }).first().click();
    await p.waitForTimeout(2500);
    await p.getByText('Show 50', { exact: false }).first().click();
    await p.getByText('Show 500', { exact: true }).first().click();
    await p.waitForTimeout(1000);
    await p.locator('button', { hasText: new RegExp('^' + t + '$') }).first().click();
    await p.waitForTimeout(1200);
    const radky = await p.$$eval('table tbody tr', rows => rows.map(r => ({
      img: (r.querySelector('img[src*="contour"]') || {}).src || '',
      bunky: [...r.querySelectorAll('td')].map(td => td.innerText.replace(/\s+/g, ' ').trim())
    })));
    const vysledek = [];
    for (const r of radky) {
      const m = r.img.match(/contour\/[a-z_-]+?-([A-Za-z0-9_]+)\.png/i);
      if (!m) continue; // radek "Average of Selection"
      const c = r.bunky.filter(x => x !== '');
      const n = c.length; // ... nazev, damage, frags, spots, defense, winrate
      const v = c.slice(n - 5).map(cislo);
      if (v.some(Number.isNaN)) continue;
      vysledek.push({ tag: m[1], nazev: c[n - 6], tier: t, expDamage: v[0], expFrag: v[1], expSpot: v[2], expDef: v[3], expWinRate: v[4] });
    }
    return vysledek;
  } finally { await p.close(); }
}

(async () => {
  const browser = await chromium.launch();
  const vse = [];
  for (const t of ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX', 'X', 'XI']) {
    let r = [];
    for (let pokus = 0; pokus < 2 && !r.length; pokus++) {
      try { r = await patro(browser, t); } catch (e) { console.error(`Patro ${t}, pokus ${pokus + 1}: ${e.message}`); }
    }
    console.log(`Patro ${t}: ${r.length} tanku`);
    vse.push(...r);
  }
  await browser.close();
  if (vse.length < 500) { console.error('Prilis malo tanku, nic neukladam.'); process.exit(1); }
  fs.writeFileSync(out, JSON.stringify(vse));
  console.log('Celkem tanku:', vse.length);
})();
