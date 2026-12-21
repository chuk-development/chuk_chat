// The two nine-point traces move out of the selected profiles into the skill overlay.
window.compare = function compare(c, t) {
  const sky = "#92edff",
    honey = "#ffc976";
  const clamp = (x) => Math.max(0, Math.min(1, x));
  const ease = (x) => clamp(x) ** 2 * (3 - 2 * clamp(x));
  const mix = (a, b, f) => a + (b - a) * f;
  const barY = [
    323, 301, 302, 291, 265, 261, 274, 264, 271, 282, 268, 262, 286, 267, 276,
    258, 244, 207, 181, 183, 199, 230, 242, 260, 276, 288, 301, 296, 292, 298,
    281, 268, 267, 256, 254, 265, 256, 243, 250, 265, 258, 263, 274, 285, 286,
    292, 303, 337, 359, 369, 349, 343, 348, 366, 382, 409, 393, 367, 349, 333,
    329, 334, 352, 365,
  ];
  const step = 14.06;
  const x = (i) => 46 + i * step;
  const camera = [
    // absolute seconds, centre, scale, roll
    [21.1, 530, 316, 1.05, 0],
    [21.29, 810, 360, 3.14, -0.025],
    [21.55, 791, 343, 2.84, -0.003],
    [21.7, 753, 348, 2.63, 0.012],
    [22.05, 490, 307, 2.35, 0.043],
    [22.42, 212, 217, 2.3, -0.033],
    [22.67, 225, 227, 2.55, -0.017],
    [23.19, 232, 231, 2.46, 0.003],
    [23.49, 529, 310, 1.03, 0],
    [23.6, 544, 337, 1.23, 0.017],
    [23.88, 371, 464, 2.28, -0.022],
    [24.32, 481, 447, 2.68, 0.012],
    [24.73, 409, 421, 3.26, -0.005],
    [24.95, 406, 417, 3.2, 0],
    [25.22, 540, 304, 1, 0],
    [25.97, 540, 304, 1, 0],
  ];
  const pos = camera[0].slice();
  for (let i = 1; i < camera.length; i++) {
    const a = camera[i - 1],
      b = camera[i],
      p = ease((t - a[0]) / (b[0] - a[0]));
    for (let j = 1; j <= 4; j++) pos[j] += (b[j] - a[j]) * p;
  }
  const [, cx, cy, z, theta] = pos;
  const rect = (x, y, w, h, fill) => {
    c.fillStyle = fill;
    c.fillRect(x, y, w, h);
  };
  function path(points, col, width) {
    c.beginPath();
    for (const pt of points) c.lineTo(...pt);
    c.strokeStyle = col;
    c.lineWidth = width;
    c.stroke();
  }
  function dot([u, v], r, col) {
    c.fillStyle = col;
    c.beginPath();
    c.arc(u, v, r, 0, Math.PI * 2);
    c.fill();
  }
  function glow([u, v], r, col, a = 1) {
    const g = c.createRadialGradient(u, v, 0, u, v, r);
    g.addColorStop(0, col);
    g.addColorStop(0.22, col + "70");
    g.addColorStop(1, col + "00");
    c.save();
    c.globalAlpha *= a;
    c.globalCompositeOperation = "lighter";
    rect(u - r, v - r, 2 * r, 2 * r, g);
    c.restore();
  }
  function text(s, u, v, size, color) {
    c.font = "500 " + size + "px Inter, sans-serif";
    c.fillStyle = color;
    c.fillText(s, u, v);
  }
  function tag(s, u, v, col, p = 1) {
    if (p <= 0) return;
    c.save();
    c.translate(u, v);
    c.globalAlpha *= p;
    c.scale(p, p);
    c.font = "500 12px Inter, sans-serif";
    const w = c.measureText(s).width + 11;
    c.fillStyle = col;
    c.beginPath();
    c.roundRect(-w / 2, -22, w, 20, 3);
    c.fill();
    c.beginPath();
    c.moveTo(-5, -3);
    c.lineTo(0, 2);
    c.lineTo(5, -3);
    c.fill();
    text(s, 0, -11, 12, "#111216");
    c.restore();
  }
  c.save();
  c.lineCap = c.lineJoin = "round";
  c.letterSpacing = "0px";
  c.textAlign = "center";
  c.textBaseline = "middle";
  const bg = c.createLinearGradient(0, 0, 0, 810);
  bg.addColorStop(0, "#101116");
  bg.addColorStop(0.8, "#14151b");
  bg.addColorStop(1, "#0f1015");
  rect(0, 0, 1440, 810, bg);
  c.translate(720, 405);
  c.rotate(theta);
  c.scale((z * 4) / 3, (z * 4) / 3);
  c.translate(-cx, -cy);
  for (let i = 0; i < 15; i++) {
    const v = 90 + i * 32.5;
    rect(0, v, 985, 0.65, "#ffffff0d");
    text("$" + (120 - 4 * i) + "k", 1005, v, 9, "#96999f");
  }
  for (let j = 0; j < 7; j++) {
    const u = 80 + j * 147;
    rect(u, 67, 0.7, 492, "#ffffff0b");
    text("Role " + String(3 + j * 10).padStart(2, "0"), u, 569, 10, "#898d97");
  }
  c.save();
  c.textAlign = "left";
  text("Salary ranges   /   64 roles", 52, 87, 13, "#dbdce3");
  text("CV skill comparison", 52, 105, 10, "#9799a4");
  c.restore();
  const traceA = [503, 491, 445, 438, 415, 424, 410, 457, 461];
  const traceB = [503, 500, 477, 466, 409, 429, 415, 458, 470];
  const goldLine = [
    [216, 286],
    [230, 267],
    [244, 276],
    [258, 258],
    [272, 244],
    [286, 207],
    [300, 181],
    [314, 183],
    [328, 199],
  ];
  const skyLine = [
    [819, 409],
    [833, 393],
    [847, 367],
    [861, 349],
    [875, 333],
    [889, 329],
    [903, 334],
    [917, 352],
    [931, 365],
  ];
  const spread = ease((t - 23.48) / 0.54);
  function frame(u, v, h, col, label, p) {
    if (p <= 0) return;
    c.save();
    c.globalAlpha *= p * (1 - 0.39 * spread);
    rect(u, v, 116, h, col + "16");
    c.strokeStyle = col + "9c";
    c.lineWidth = 0.85;
    c.strokeRect(u, v, 116, h);
    tag(label, u + 58, v - 4, col, p);
    c.restore();
  }
  frame(813, 293, 151, sky, "Your skills", ease((t - 21.16) / 0.14));
  frame(212, 141, 161, honey, "Best match", ease((t - 22.72) / 0.18));
  for (let i = 0; i < barY.length; i++) {
    const y = barY[i],
      h =
        10 +
        Math.abs(Math.sin(i * 12.61 + i * i)) * 16 +
        (i % 9 === 1 ? 17 : 0);
    const color = y <= (barY[i - 1] ?? 330) ? "#19b694" : "#ed3659";
    c.fillStyle = color;
    c.beginPath();
    c.roundRect(x(i) - 4.5, y - h / 2, 9, h, 3.3);
    c.fill();
  }
  if (t > 21.59 && t < 22.65) {
    const p = clamp((t - 21.59) / 1.06);
    const u = 806 - 798 * p;
    const i = Math.round((u - 46) / step);
    const v = barY[Math.max(0, i)] - 64;
    c.save();
    c.globalAlpha = Math.min(1, p * 9, (1 - p) * 9);
    rect(u - 66, v, 116, 132, sky + "13");
    c.strokeStyle = sky + "72";
    c.lineWidth = 0.9;
    c.strokeRect(u - 66, v, 116, 132);
    const g = c.createLinearGradient(u - 41, 0, u + 41, 0);
    g.addColorStop(0, sky + "00");
    g.addColorStop(0.5, sky + "4a");
    g.addColorStop(1, sky + "00");
    rect(u - 41, v, 82, 132, g);
    rect(u, v, 1, 132, sky);
    glow([u, barY[Math.max(0, i)]], 34, sky, 0.68);
    c.restore();
  }
  // Fade the upper chart during the push-in. Keep the two outlines in frame.
  if (t > 23.42) {
    const dim = ease((t - 23.42) / 0.24) * (1 - ease((t - 24.97) / 0.26));
    rect(-40, 0, 1140, 588, "rgba(7,8,14," + 0.58 * dim + ")");
  }
  function trace(source, target, col, start) {
    const p = clamp((t - start) / 0.34);
    if (!p) return;
    const pts = source.map(([u, v], i) => {
      const f = ease((t - 23.47 - i * 0.048) / 0.43);
      return [mix(u, 206 + i * 51.2, f), mix(v, target[i], f)];
    });
    let head = 8 * p;
    const partial = pts.slice(0, 1 + Math.floor(head));
    if (p < 1) {
      const k = Math.floor(head);
      partial.push(pts[k].map((v, j) => mix(v, pts[k + 1][j], head - k)));
    }
    const alpha = 1 - ease((t - 23.27) / 0.17) + ease((t - 23.45) / 0.15);
    c.save();
    c.globalAlpha *= alpha;
    path(partial, col + "15", 4.8);
    path(partial, col, 1 + 1.1 * spread);
    partial.forEach((v, i) => {
      dot(v, 1.2 + spread * 3.25, col);
      const flash = Math.max(0, 1 - Math.abs(t - (23.67 + i * 0.063)) / 0.135);
      if (flash) glow(v, 13, col, flash * 0.86);
    });
    if (p < 1) {
      const h = partial[partial.length - 1];
      glow(h, 24, col);
      dot(h, 2.2, "#fff");
    }
    c.restore();
  }
  trace(goldLine, traceB, honey, 22.84);
  trace(skyLine, traceA, sky, 21.21);
  tag("93.1% match", 411, 394, "#f8f8fb", ease((t - 24.55) / 0.12));
  c.restore();
};
