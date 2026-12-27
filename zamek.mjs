// Heslo k webu: zasifruje vsechny *.html v zadane slozce, otevrou se az po zadani hesla.
// Heslo se bere jen z prostredi (GitHub secret HESLO); bez nej se nezmeni nic.
// Chrani pred nahodnymi navstevniky stranek; data ve vetvich repozitare tim zamcena nejsou.
//   node zamek.mjs <slozka>
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';

const ITERACE = 600000;
// stala sul, aby si prohlizec mohl klic zapamatovat i po dalsi aktualizaci webu
const SUL = crypto.createHash('sha256').update('wot-odchody/web').digest().subarray(0, 16);

const slozka = process.argv[2];
const heslo = process.env.HESLO;
if (!heslo) {
  console.log('HESLO není nastavené, web zůstává bez hesla.');
} else {
  const klic = crypto.pbkdf2Sync(heslo.normalize('NFC'), SUL, ITERACE, 32, 'sha256');
  const sablona = fs.readFileSync(new URL('./zamek-sablona.html', import.meta.url), 'utf8');
  const stranky = fs.readdirSync(slozka).filter(f => f.endsWith('.html'));
  for (const f of stranky) {
    const cesta = path.join(slozka, f);
    const iv = crypto.randomBytes(12);
    const c = crypto.createCipheriv('aes-256-gcm', klic, iv);
    const telo = Buffer.concat([c.update(zlib.gzipSync(fs.readFileSync(cesta))), c.final(), c.getAuthTag()]);
    fs.writeFileSync(cesta, sablona
      .replace('__SUL__', SUL.toString('base64'))
      .replace('__ITERACE__', String(ITERACE))
      .replace('__IV__', iv.toString('base64'))
      .replace('__DATA__', telo.toString('base64')));
  }
  console.log(`Zamčeno stránek: ${stranky.length}`);
}
