// Isometric pictures of build canvases for the Builds tab (0.4.0 M21.24):
// the same view as internal/voxbuild/voxiso.go, which draws blueprint
// thumbnails. Cells are canvas cells (x + sx * (z + sz * y), colour i is
// colours[i - 1], 0 is air); the view looks from the +x, +y, +z corner.

const SHADE = { top: 1.0, east: 0.8, south: 0.64 };
const EDGE = "rgba(0, 0, 0, 0.18)"; // face borders: blocks stay countable

// decodeCells turns run-length cells (pairs of run - 1, colour), as the
// API sends them in base64, into one byte a cell.
export function decodeCells(b64, n) {
  const raw = Uint8Array.from(atob(b64 || ""), (c) => c.charCodeAt(0));
  const out = new Uint8Array(n);
  let at = 0;
  for (let i = 0; i + 1 < raw.length && at < n; i += 2) {
    const run = raw[i] + 1;
    out.fill(raw[i + 1], at, Math.min(n, at + run));
    at += run;
  }
  return out;
}

function rgb(hex) {
  const v = parseInt(String(hex || "").slice(1), 16);
  return Number.isNaN(v) ? [200, 200, 200] : [(v >> 16) & 255, (v >> 8) & 255, v & 255];
}

// greys stands in for a palette the page does not know.
function greys(n) {
  return Array.from({ length: n }, (_, i) => {
    const g = Math.round(235 - (i * 170) / Math.max(1, n - 1)).toString(16).padStart(2, "0");
    return "#" + g + g + g;
  });
}

// draw paints cells (size [sx, sy, sz]) on a <canvas> of css size px,
// sharp on high-density screens. It returns how many blocks it drew.
export function draw(canvas, cells, size, colours, px = 160) {
  const [sx, sy, sz] = size;
  const dpr = Math.min(window.devicePixelRatio || 1, 3);
  canvas.width = canvas.height = Math.round(px * dpr);
  canvas.style.width = canvas.style.height = px + "px";
  const ctx = canvas.getContext("2d");
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
  ctx.clearRect(0, 0, px, px);
  let top = 0;
  for (const c of cells) top = Math.max(top, c);
  const pal = (colours && colours.length ? colours : greys(Math.max(top, 1))).map(rgb);
  const at = (x, y, z) => (x < 0 || y < 0 || z < 0 || x >= sx || y >= sy || z >= sz ? 0 : cells[x + sx * (z + sz * y)]);
  // a is half a cube's width; the outline spans sx + sz across and
  // (sx + sz) / 2 + sy down, in a.
  const margin = px * 0.06;
  const a = Math.min((px - 2 * margin) / (sx + sz), (px - 2 * margin) / ((sx + sz) / 2 + sy));
  const ox = (px - (sx + sz) * a) / 2 + sz * a;
  const oy = (px - ((sx + sz) / 2 + sy) * a) / 2 + sy * a;
  const P = (X, Y, Z) => [ox + (X - Z) * a, oy + ((X + Z) * a) / 2 - Y * a];
  const list = [];
  for (let y = 0; y < sy; y++) {
    for (let z = 0; z < sz; z++) {
      for (let x = 0; x < sx; x++) {
        const c = cells[x + sx * (z + sz * y)];
        if (!c) continue;
        const t = !at(x, y + 1, z), e = !at(x + 1, y, z), s = !at(x, y, z + 1);
        if (t || e || s) list.push([x + y + z, x, y, z, c, t, e, s]);
      }
    }
  }
  if (!list.length) {
    ctx.fillStyle = "#9AA4B5"; // --muted
    ctx.font = "13px system-ui, sans-serif";
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.fillText("Empty", px / 2, px / 2);
    return 0;
  }
  list.sort((p, q) => p[0] - q[0]); // nearer cubes last: a correct painter's order on a grid
  ctx.lineWidth = Math.max(0.5, a / 10);
  ctx.strokeStyle = EDGE;
  ctx.lineJoin = "round";
  const face = (pts, base, shade) => {
    ctx.beginPath();
    ctx.moveTo(...pts[0]);
    for (let i = 1; i < pts.length; i++) ctx.lineTo(...pts[i]);
    ctx.closePath();
    ctx.fillStyle = "rgb(" + base.map((v) => Math.round(v * shade)).join(",") + ")";
    ctx.fill();
    if (a >= 3) ctx.stroke();
  };
  for (const [, x, y, z, c, t, e, s] of list) {
    const base = pal[Math.min(c, pal.length) - 1];
    if (t) face([P(x, y + 1, z), P(x + 1, y + 1, z), P(x + 1, y + 1, z + 1), P(x, y + 1, z + 1)], base, SHADE.top);
    if (e) face([P(x + 1, y + 1, z), P(x + 1, y + 1, z + 1), P(x + 1, y, z + 1), P(x + 1, y, z)], base, SHADE.east);
    if (s) face([P(x, y + 1, z + 1), P(x + 1, y + 1, z + 1), P(x + 1, y, z + 1), P(x, y, z + 1)], base, SHADE.south);
  }
  return list.length;
}
