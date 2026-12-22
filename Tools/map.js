const fs = require('fs');
const path = require('path');
const [, , countriesFile, placesFile, outDir] = process.argv;
const RAD = Math.PI / 180;
const FIX = { 'N. Cyprus': 'CY', 'Somaliland': 'SO', 'Siachen Glacier': 'IN' };
const SHORT = {"CN":"Китай","AE":"ОАЭ","KR":"Южная Корея","KP":"КНДР","CD":"ДР Конго","CF":"ЦАР","DO":"Доминикана","XK":"Косово","PG":"Папуа Новая Гвинея"};
const NEAR_STEP = 0.55;
const FINE_STEP = 0.3;

const features = JSON.parse(fs.readFileSync(countriesFile)).features;
const shapes = features.map(f => {
  const p = f.properties;
  const polys = f.geometry.type === 'Polygon' ? [f.geometry.coordinates] : f.geometry.coordinates;
  return {
    code: p.ISO_A2_EH === '-99' ? FIX[p.NAME] : p.ISO_A2_EH,
    ru: p.NAME_RU, en: p.NAME, lat: p.LABEL_Y, lon: p.LABEL_X,
    main: p.ISO_A2_EH !== '-99',
    polys: polys.map(rings => {
      let box = [180, 90, -180, -90];
      for (const [x, y] of rings[0]) {
        box = [Math.min(box[0], x), Math.min(box[1], y), Math.max(box[2], x), Math.max(box[3], y)];
      }
      return { rings, box };
    })
  };
});

function span(polys) {
  const sizes = polys.map(p => {
    const [w, s, e, n] = p.box;
    return [(e - w) * Math.cos((s + n) / 2 * RAD), n - s];
  });
  const [width, height] = sizes.reduce((a, b) => a[0] * a[1] > b[0] * b[1] ? a : b);
  return +Math.max(width, height, 0.1).toFixed(2);
}

const codes = [...new Set(shapes.map(s => s.code))].sort();
const countries = codes.map(code => {
  const s = shapes.find(x => x.code === code && x.main) || shapes.find(x => x.code === code);
  return { c: code, n: SHORT[code] || s.ru, e: s.en, lat: +s.lat.toFixed(2), lon: +s.lon.toFixed(2), s: span(s.polys) };
});
const indexOf = Object.fromEntries(codes.map((c, i) => [c, i]));

function inRing(ring, x, y) {
  let inside = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const [xi, yi] = ring[i];
    const [xj, yj] = ring[j];
    if ((yi > y) !== (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) inside = !inside;
  }
  return inside;
}

function codeAt(x, y) {
  for (const s of shapes) {
    for (const p of s.polys) {
      if (x < p.box[0] || x > p.box[2] || y < p.box[1] || y > p.box[3]) continue;
      if (inRing(p.rings[0], x, y) && !p.rings.slice(1).some(r => inRing(r, x, y))) return s.code;
    }
  }
  return null;
}

function grid(step, level) {
  const out = [];
  let row = 0;
  for (let lat = -84; lat <= 84; lat += step, row++) {
    const n = Math.max(1, Math.round(360 * Math.cos(lat * RAD) / step));
    for (let i = 0; i < n; i++) {
      let lon = -180 + (i + (row % 2 ? 0.5 : 0)) * 360 / n;
      const code = codeAt(lon, lat);
      if (code) out.push([lat, lon, indexOf[code], level]);
    }
  }
  const seen = new Set(out.map(d => d[2]));
  countries.forEach((c, i) => { if (!seen.has(i)) out.push([c.lat, c.lon, i, level]); });
  return out;
}

const near = grid(NEAR_STEP, 0);
const fine = grid(FINE_STEP, 1);
const dots = near.concat(fine);
const buf = Buffer.alloc(dots.length * 6);
dots.forEach(([lat, lon, c, level], i) => {
  buf.writeInt16LE(Math.round(lat * 100), i * 6);
  buf.writeInt16LE(Math.round(lon * 100), i * 6 + 2);
  buf.writeUInt8(c, i * 6 + 4);
  buf.writeUInt8(level, i * 6 + 5);
});

const lines = [];
const isSeam = (a, b) => (Math.abs(a[0]) > 179.98 && Math.abs(b[0]) > 179.98) || (a[1] < -89.5 && b[1] < -89.5);
for (const code of codes) {
  for (const s of shapes.filter(x => x.code === code)) {
    for (const ring of s.polys.flatMap(p => p.rings)) {
      let last = null;
      ring.forEach((point, i) => {
        const before = ring[i - 1];
        const isStart = !before || isSeam(before, point);
        const parts = isStart ? 1 : Math.ceil(Math.max(Math.abs(point[0] - before[0]), Math.abs(point[1] - before[1])));
        for (let k = 1; k <= Math.max(1, parts); k++) {
          const at = isStart ? point : [0, 1].map(j => before[j] + (point[j] - before[j]) * k / parts);
          const packed = at.map(v => Math.round(v * 100));
          if (!isStart && last && packed[0] === last[0] && packed[1] === last[1]) continue;
          lines.push([packed[1], packed[0], indexOf[code], isStart ? 1 : 0]);
          last = packed;
        }
      });
    }
  }
}
const borders = Buffer.alloc(lines.length * 6);
lines.forEach(([lat, lon, c, start], i) => {
  borders.writeInt16LE(lat, i * 6);
  borders.writeInt16LE(lon, i * 6 + 2);
  borders.writeUInt8(c, i * 6 + 4);
  borders.writeUInt8(start, i * 6 + 5);
});

const cities = JSON.parse(fs.readFileSync(placesFile)).features.map(f => {
  const p = f.properties;
  const lat = +p.LATITUDE.toFixed(2);
  const lon = +p.LONGITUDE.toFixed(2);
  const code = indexOf[p.ISO_A2] !== undefined ? p.ISO_A2 : codeAt(lon, lat);
  return { n: p.NAME_RU || p.NAME, e: p.NAMEASCII || p.NAME, c: code || '', lat, lon, r: p.SCALERANK, p: Math.max(0, p.POP_MAX) };
}).filter(c => c.c).sort((a, b) => a.r - b.r || b.p - a.p);

fs.mkdirSync(outDir, { recursive: true });
fs.writeFileSync(path.join(outDir, 'dots.bin'), buf);
fs.writeFileSync(path.join(outDir, 'borders.bin'), borders);
fs.writeFileSync(path.join(outDir, 'countries.json'), JSON.stringify(countries));
fs.writeFileSync(path.join(outDir, 'cities.json'), JSON.stringify(cities));
console.log({ near: near.length, fine: fine.length, lines: lines.length, countries: countries.length, cities: cities.length });
