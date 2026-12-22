const fs = require('fs');
const [, , source, target, ...wanted] = process.argv;
const data = fs.readFileSync(source);

function varint(at) {
  let value = 0;
  let scale = 1;
  let i = at;
  for (;;) {
    const b = data[i++];
    value += (b & 127) * scale;
    if (b < 128) return [value, i];
    scale *= 128;
  }
}

const found = {};
let at = 0;
while (at < data.length) {
  const start = at;
  const [tag, afterTag] = varint(at);
  const [size, body] = varint(afterTag);
  if (tag !== 10) throw new Error('unexpected tag ' + tag);
  const end = body + size;
  const [, afterName] = varint(body);
  const [length, name] = varint(afterName);
  const code = data.toString('utf8', name, name + length).toLowerCase();
  if (wanted.includes(code)) found[code] = data.subarray(start, end);
  at = end;
}
const missing = wanted.filter(w => !found[w]);
if (missing.length) throw new Error('missing ' + missing.join());
fs.writeFileSync(target, Buffer.concat(wanted.map(w => found[w])));
console.log(target, wanted.map(w => w + ':' + found[w].length).join(' '));
