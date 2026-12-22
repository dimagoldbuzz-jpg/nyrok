const fs = require('fs');
const path = require('path');
const { topology } = require('topojson-server');
const { feature } = require('topojson-client');
const { presimplify, simplify, filter, filterWeight } = require('topojson-simplify');
const earcut = require('earcut').default || require('earcut');
const [, , countriesFile, placesFile, outDir] = process.argv;
const RAD = Math.PI / 180;
const FIX = { 'N. Cyprus': 'CY', 'Somaliland': 'SO', 'Siachen Glacier': 'IN' };
const SHORT = {"CN":"Китай","AE":"ОАЭ","KR":"Южная Корея","KP":"КНДР","CD":"ДР Конго","CF":"ЦАР","DO":"Доминикана","XK":"Косово","PG":"Папуа Новая Гвинея"};
const DETAIL = 0.012;
const ISLAND = 0.05;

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


const smooth = arc => {
  if (arc.length < 3) return arc;
  const isLoop = arc[0][0] === arc.at(-1)[0] && arc[0][1] === arc.at(-1)[1];
  const mix = (a, b, t) => [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t];
  const body = arc.slice(1).flatMap((p, i) => [mix(arc[i], p, 0.25), mix(arc[i], p, 0.75)]);
  return isLoop ? [...body, body[0]] : [arc[0], ...body.slice(1, -1), arc.at(-1)];
};
features.forEach((f, i) => { f.id = i; });
const raw = topology({ c: { type: 'FeatureCollection', features } });
const lean = filter(simplify(presimplify(raw), DETAIL), filterWeight(raw, ISLAND));
lean.arcs = lean.arcs.map(arc => smooth(smooth(arc.map(p => [p[0], p[1]]))));
function parts(geometry) {
  if (!geometry) return [];
  return (geometry.type === 'Polygon' ? [geometry.coordinates] : geometry.coordinates).filter(p => p[0] && p[0].length > 3);
}

const kept = new Map(feature(lean, lean.objects.c).features.map(f => [f.id, f.geometry]));
const drawn = shapes.map((s, i) => ({ code: s.code, polys: parts(kept.get(i)) }));
for (const code of codes) {
  if (drawn.some(d => d.code === code && d.polys.length)) continue;
  const index = shapes.findIndex(s => s.code === code);
  drawn[index].polys = [parts(features[index].geometry).reduce((a, b) => a[0].length > b[0].length ? a : b)];
}
for (const d of drawn) d.rings = d.polys.flat();

const lines = [];
const isSeam = (a, b) => (Math.abs(a[0]) > 179.98 && Math.abs(b[0]) > 179.98) || (a[1] < -89.5 && b[1] < -89.5);
for (const code of codes) {
  for (const s of drawn.filter(x => x.code === code)) {
    for (const ring of s.rings) {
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

const SPLIT = 6;
const corners = [];
const cornerAt = new Map();
const mesh = [];
const corner = (x, y) => {
  const lat = Math.round(y * 100);
  const lon = Math.round(x * 100);
  const key = lat * 100000 + lon;
  if (!cornerAt.has(key)) {
    cornerAt.set(key, corners.length);
    corners.push([lat, lon]);
  }
  return cornerAt.get(key);
};
const far = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);
function split(a, b, c, code) {
  const sides = [[far(a, b), a, b, c], [far(b, c), b, c, a], [far(c, a), c, a, b]].sort((p, q) => q[0] - p[0]);
  const [size, p, q, r] = sides[0];
  if (size > SPLIT) {
    const m = [(p[0] + q[0]) / 2, (p[1] + q[1]) / 2];
    split(p, m, r, code);
    split(m, q, r, code);
    return;
  }
  const ids = [a, b, c].map(v => corner(v[0], v[1]));
  if (new Set(ids).size === 3) mesh.push([code, ...ids]);
}
for (const code of codes) {
  for (const poly of drawn.filter(d => d.code === code).flatMap(d => d.polys)) {
    const flat = poly.flat();
    const holes = poly.slice(0, -1).map((_, i) => poly.slice(0, i + 1).reduce((n, r) => n + r.length, 0));
    const found = earcut(flat.flatMap(p => [p[0], p[1]]), holes);
    for (let i = 0; i < found.length; i += 3) split(flat[found[i]], flat[found[i + 1]], flat[found[i + 2]], indexOf[code]);
  }
}
const land = Buffer.alloc(8 + corners.length * 4 + mesh.length * 12 + codes.length * 4);
land.writeUInt32LE(corners.length, 0);
land.writeUInt32LE(mesh.length, 4);
corners.forEach(([lat, lon], i) => {
  land.writeInt16LE(lat, 8 + i * 4);
  land.writeInt16LE(lon, 10 + i * 4);
});
mesh.forEach(([, a, b, c], i) => [a, b, c].forEach((v, k) => land.writeUInt32LE(v, 8 + corners.length * 4 + i * 12 + k * 4)));
const sizes = codes.map(() => 0);
mesh.forEach(m => sizes[m[0]]++);
sizes.forEach((n, i) => land.writeUInt32LE(n, 8 + corners.length * 4 + mesh.length * 12 + i * 4));

const cities = JSON.parse(fs.readFileSync(placesFile)).features.map(f => {
  const p = f.properties;
  const lat = +p.LATITUDE.toFixed(2);
  const lon = +p.LONGITUDE.toFixed(2);
  const code = indexOf[p.ISO_A2] !== undefined ? p.ISO_A2 : codeAt(lon, lat);
  return { n: p.NAME_RU || p.NAME, e: p.NAMEASCII || p.NAME, c: code || '', lat, lon, r: p.SCALERANK, p: Math.max(0, p.POP_MAX) };
}).filter(c => c.c).sort((a, b) => a.r - b.r || b.p - a.p);

fs.mkdirSync(outDir, { recursive: true });
fs.writeFileSync(path.join(outDir, 'borders.bin'), borders);
fs.writeFileSync(path.join(outDir, 'land.bin'), land);
fs.writeFileSync(path.join(outDir, 'countries.json'), JSON.stringify(countries));
fs.writeFileSync(path.join(outDir, 'cities.json'), JSON.stringify(cities));
console.log({ lines: lines.length, corners: corners.length, triangles: mesh.length, countries: countries.length, cities: cities.length });
