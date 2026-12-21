// Each range represents a job listing. The colors distinguish adjacent pay bands.
// Camera and cursor keyframes use the original 30 fps clock and a 1440 × 810 stage.
window.hero = function hero(c, t) {
  const f = t * 30;
  const unit = (n) => Math.max(0, Math.min(1, n));
  const smooth = (n) => unit(n) ** 2 * (3 - 2 * unit(n));
  const noise = (n) => {
    let x = Math.sin(128.42 * n + 17) * 42847.37;
    return x - Math.floor(x);
  };
  function path(keys) {
    let j = 0;
    while (j < keys.length - 2 && f > keys[j + 1][0]) j++;
    const a = keys[j],
      b = keys[j + 1],
      p = keys[Math.max(0, j - 1)],
      q = keys[Math.min(keys.length - 1, j + 2)];
    const s = unit((f - a[0]) / (b[0] - a[0]));
    return a.slice(1).map((_, k) => {
      const i = k + 1,
        slope = (u, v) => (u * v <= 0 ? 0 : (2 * u * v) / (u + v));
      return (
        a[i] +
        smooth(s) * (b[i] - a[i]) +
        s *
          (1 - s) *
          ((1 - s) * slope(a[i] - p[i], b[i] - a[i]) -
            s * slope(b[i] - a[i], q[i] - b[i]))
      );
    });
  }
  function line(points, col, width = 1, dash = []) {
    c.beginPath();
    for (const [x, y] of points) c.lineTo(x, y);
    c.strokeStyle = col;
    c.lineWidth = width;
    c.setLineDash(dash);
    c.stroke();
    c.setLineDash([]);
  }
  function glow(x, y, w, h, col, a) {
    c.save();
    c.translate(x, y);
    c.scale(w, h);
    c.globalAlpha *= unit(a);
    const g = c.createRadialGradient(0, 0, 0, 0, 0, 1);
    g.addColorStop(0, col);
    g.addColorStop(0.33, col + "70");
    g.addColorStop(1, col + "00");
    c.fillStyle = g;
    c.fillRect(-1, -1, 2, 2);
    c.restore();
  }
  function type(s, x, y, col, size = 20) {
    c.font = "500 " + size + "px Inter, sans-serif";
    c.textAlign = "center";
    c.textBaseline = "middle";
    c.fillStyle = col;
    c.fillText(s, x, y);
  }
  function cursor(name, col, keys) {
    if (f < keys[0][0]) return;
    const [x, y, scale, rot] = path(keys);
    c.save();
    c.translate(x, y);
    c.rotate(rot);
    c.scale(scale, scale);
    c.font = "720 26px Inter, sans-serif";
    c.letterSpacing = "-1px";
    c.textAlign = "center";
    c.textBaseline = "middle";
    const w = c.measureText(name).width + 37;
    c.globalCompositeOperation = "lighter";
    glow(45 + w / 2, 53, w * 0.94, 89, col, 0.55);
    glow(14, 15, 55, 55, col, 0.45);
    c.globalCompositeOperation = "source-over";
    const g = c.createLinearGradient(46, 45, 46 + w, 62);
    g.addColorStop(0, "#fff");
    g.addColorStop(0.56, col + "ff");
    g.addColorStop(1, col);
    c.fillStyle = g;
    c.shadowColor = col;
    c.shadowBlur = 22;
    c.beginPath();
    c.roundRect(45, 30, w, 46, 24);
    c.fill();
    c.shadowBlur = 0;
    c.fillStyle = "#fffd";
    c.fillRect(48, 50, 1, 5);
    c.fillStyle = "#0b1020";
    c.fillText(name, 45 + w / 2, 53);
    const arrow = c.createLinearGradient(0, 0, 30, 31);
    arrow.addColorStop(0, "#ffffff");
    arrow.addColorStop(1, col);
    c.fillStyle = arrow;
    c.shadowColor = col;
    c.shadowBlur = 18;
    c.beginPath();
    c.moveTo(0, 0);
    c.lineTo(35, 13);
    c.quadraticCurveTo(39, 14, 35, 18);
    c.lineTo(18, 36);
    c.quadraticCurveTo(14, 40, 13, 35);
    c.closePath();
    c.fill();
    c.restore();
  }
  c.save();
  c.letterSpacing = "0px";
  c.lineCap = "round";
  c.lineJoin = "round";
  const base = c.createLinearGradient(0, 0, 0, 810);
  base.addColorStop(0, "#191a21");
  base.addColorStop(1, "#111419");
  c.fillStyle = base;
  c.fillRect(0, 0, 1440, 810);
  const [x, y, z, angle] = path([
    [47, 1090, 685, 10, 0.052],
    [50, 990, 614, 10, 0.015],
    [54, 714, 366, 9.25, -0.36],
    [58, 738, 390, 8.6, -0.215],
    [62, 720, 413, 7.85, 0.055],
    [66, 708, 412, 6.6, 0.19],
    [70, 720, 337, 4.55, 0.063],
    [74, 760, 397, 3.8, -0.028],
    [78, 936, 350, 3.12, -0.036],
    [82, 955, 444, 2.88, -0.062],
    [86, 817, 455, 2.75, -0.088],
    [90, 566, 449, 2.74, -0.028],
    [94, 440, 375, 2.54, 0.047],
    [98, 574, 377, 2.36, 0.097],
    [104, 701, 482, 2.03, -0.034],
    [110, 585, 450, 1.92, -0.13],
    [116, 619, 418, 1.51, -0.066],
    [122, 688, 483, 1.22, 0.047],
    [128, 734, 534, 1.085, 0.054],
    [134, 766, 535, 1.016, 0.031],
    [140, 752, 515, 0.991, -0.034],
    [150, 751, 529, 0.982, -0.047],
    [160, 765, 531, 1, -0.027],
    [170, 765, 555, 1, 0],
    [180, 768, 553, 1.005, 0.014],
    [187, 785, 542, 1.12, 0.025],
    [194, 823, 492, 1.78, 0.057],
  ]);
  const lead = smooth((f - 62) / 12),
    focus = 555 + 62 * lead;
  c.save();
  c.translate(x, y);
  c.rotate(angle);
  c.scale(z, z);
  c.translate(-765, -555);
  c.save();
  c.globalAlpha = 0.27 + 0.73 * smooth((f - 62) / 17);
  for (let i = 0; i < 12; i++)
    line(
      [
        [-300, 10 + i * 85],
        [1800, 10 + i * 85],
      ],
      "#a7b5ee0d",
      0.9,
    );
  for (let i = 0; i < 9; i++)
    line(
      [
        [100 + i * 200, -200],
        [100 + i * 200, 1100],
      ],
      "#a7b5ee0c",
      0.85,
    );
  c.restore();
  const levels = [
    725,
    666,
    615,
    562,
    635,
    690,
    654,
    565,
    649,
    629,
    600,
    451,
    522,
    467,
    621,
    647,
    665,
    741,
    663,
    505,
    490,
    516,
    561,
    520,
    431,
    489,
    494,
    505,
    514,
    456,
    198,
    168,
    363,
    435,
    408,
    397,
    436,
    414,
    435,
    362,
    483,
    360,
    281,
    347,
    378,
    269,
    232,
    316,
    403,
    360,
    503,
    focus,
    548,
    464,
    521,
    493,
    563,
    576,
    530,
    484,
    428,
    471,
    357,
    321,
    354,
    315,
    268,
    372,
    335,
    324,
  ];
  const salaries = levels.map((a, i) => [765 + (i - 51) * 14.9, a]);
  const mids = salaries.map(([x, v], i) => [
    x,
    (v + levels[Math.max(0, i - 1)]) / 2,
  ]);
  const avg = mids.map(([x], i) => [
    x,
    mids.slice(Math.max(0, i - 4), i + 1).reduce((s, p) => s + p[1], 0) /
      Math.min(i + 1, 5),
  ]);
  const trend = avg.map(([x, v]) => [x, v - 45 + 55 * (1 - lead)]);
  const movingLimit = 765 + 14.9 * Math.max(0, (f - 68) / 3);
  const trace = trend.filter(([x]) => x <= movingLimit);
  line(trace, "#798cef9c", 1.8);
  if (f < 76)
    line(
      [
        [550, 575 + 40 * Math.sin((f - 53) * 0.21)],
        [680, 566],
        [765, 555 + 24 * Math.sin((f - 62) * -0.43)],
        [1000, 474],
      ],
      "#8b8ee088",
      0.76,
    );
  line(
    [
      [593, 555],
      [1700, 555],
    ],
    "#9496e063",
    1.2,
  );
  const r = smooth((f - 83) / 9);
  line(
    [
      [593, 555],
      [593 + 172 * r, 555],
    ],
    "#fa668e",
    1.6,
    [7, 6],
  );
  if (f < 75)
    line(
      [
        [400, 555],
        [1300, 555],
      ],
      "#eb294f91",
      1.32,
      [0.1, 3.3],
    );
  const teal = "#10ba9d",
    coral = "#f62b56";
  salaries.forEach(([x, v], i) => {
    const p = i <= 51 ? 1 : smooth((f - 68 - (i - 52) * 3.02) / 5);
    if (!p) return;
    const q = levels[i - 1] ?? v - 41;
    const h = (8 + Math.abs(v - q) * 0.87) * p;
    const y0 = q + (v - q) * p * 0.5;
    const color = i === 51 || v > q ? coral : teal;
    const w = 10.4;
    c.fillStyle = color;
    c.beginPath();
    c.roundRect(x - w / 2, y0 - h / 2, w, h, Math.min(w / 2, h / 2));
    c.fill();
    c.fillStyle = color + "60";
    c.fillRect(x - w / 2, 809, w, -6 - Math.abs(q - v) * 0.29 - noise(i) * 12);
  });
  function named(s, x, y, col, at, rot = 0) {
    c.save();
    c.translate(x, y);
    c.rotate(rot);
    c.globalAlpha = smooth((f - at) / 5);
    type(s, 0, 0, col);
    c.restore();
  }
  named("Current pay", 674, 537, "#ff93b0", 94);
  if (f > 107) {
    const w = 342 * smooth((f - 107) / 16);
    c.fillStyle = "#16daab18";
    c.fillRect(738, 618, w, 31);
    c.strokeStyle = "#4bdec699";
    c.lineWidth = 1.2;
    c.strokeRect(738, 618, w, 31);
    named("Base salary", 966, 601, "#8fd4cc", 116);
  }
  if (f > 118) {
    const p = smooth((f - 118) / 15);
    line(
      [
        [688, 218],
        [688 - 218 * p, 218 - 150 * p],
      ],
      "#eb6c82",
      1.5,
    );
    line(
      [
        [688, 218],
        [688 + 1012 * p, 218],
      ],
      "#8b93f8aa",
      1.15,
    );
    named("Remote", 574, 120, "#f195a3", 124, 0.595);
  }
  if (f > 130) {
    let p = smooth((f - 130) / 17);
    c.fillStyle = "#9260eb25";
    c.fillRect(733, 399, 110 * p, 61 * p);
    c.strokeStyle = "#b798f09c";
    c.strokeRect(733, 399, 110 * p, 61 * p);
    named("Bonus", 806, 422, "#e1d3fa", 134);
    line(
      [
        [253, 769],
        [363, 600],
        [363 + 230 * p, 600 - 45 * p],
      ],
      "#74deca9c",
      1.4,
    );
    named("On-site", 479, 555, "#92dccc", 142, -0.18);
  }
  if (f > 142) {
    let p = smooth((f - 142) / 17);
    line(
      [
        [470, 68],
        [470 + 340 * p, 68],
      ],
      "#7d99ff",
      1.5,
      [6, 7],
    );
    line(
      [
        [688, 218],
        [688 + 405 * p, 218],
      ],
      "#7d99ff",
      1.5,
      [6, 7],
    );
    named("$102k", 640, 48, "#b3c4ff", 148);
    named("Target pay", 890, 199, "#bfd0fc", 148);
  }
  if (f > 148) {
    line(
      [
        [940, 362],
        [940 + 280 * smooth((f - 148) / 15), 362],
      ],
      "#60d1bf",
      1.35,
      [8, 7],
    );
    named("+$20k", 1166, 342, "#a5e0d9", 153);
  }
  c.restore();
  if (f < 77) {
    c.save();
    c.globalAlpha = 1 - smooth((f - 67) / 10);
    c.globalCompositeOperation = "lighter";
    glow(x, y - 180, 1100, 1000, "#ae1029", 0.43);
    c.save();
    c.translate(x, y);
    c.rotate(angle);
    glow(0, -94, 168, 550, "#f8113a", 0.58);
    glow(0, 0, 45, 218, "#fb1843", 0.69);
    glow(0, 0, 325, 9, "#ff334f", 0.58);
    glow(0, 0, 86, 52, "#ff4035", 1);
    glow(0, 0, 32, 28, "#ffb071", 1);
    c.restore();
    for (let i = 0; i < 123; i++) {
      const age = ((f + noise(i) * 10) % 10) / 10;
      let d = age * age * (30 + 420 * noise(i + 401)),
        a = -3.6 + noise(i + 316) * 3.94;
      const sx = x + d * Math.cos(a),
        sy = y - 40 - d * Math.abs(Math.sin(a)) - (f >= 63 ? 262 : 92);
      line(
        [
          [sx, sy],
          [sx + (1 + noise(i + 581) * 26) * Math.cos(a), sy - 10 * Math.sin(a)],
        ],
        "rgba(255,154,91," + 0.78 * (1 - age) + ")",
        0.5 + noise(i + 71) * 2,
      );
    }
    const burst = Math.exp(-0.32 * (f - 62) ** 2);
    glow(x, y, 920, 112, "#bd80ff", burst);
    glow(x, y, 286, 180, "#ff88bf", burst);
    glow(x, y, 980, 42, "#d491ed", burst);
    c.restore();
  }
  cursor("DeepSeek", "#74eeff", [
    [72, -440, 310, 3.8, 0.3],
    [74, 47, 247, 2.7, 0.32],
    [78, 393, 198, 2.28, -0.04],
    [82, 419, 439, 2, 0],
    [86, 459, 455, 1.93, -0.083],
    [90, 516, 437, 1.85, 0.01],
    [94, 585, 383, 1.79, 0.67],
    [98, 982, 177, 1.47, 0.24],
    [104, 1116, 16, 1.38, -0.08],
    [110, 808, 95, 1.38, -0.12],
    [116, 817, 306, 1.16, 0.02],
    [122, 728, 339, 0.96, 0.095],
    [128, 742, 398, 0.9, 0.08],
    [134, 830, 460, 0.87, 0.01],
    [140, 1010, 350, 0.82, 0.16],
    [150, 876, 238, 1, -0.03],
    [160, 742, 198, 1, -0.07],
    [170, 775, 251, 1, 0],
    [180, 770, 250, 1, 0.025],
    [194, 733, 62, 1.34, 0.067],
  ]);
  cursor("Kimi", "#ffa973", [
    [96, 1560, 532, 2, 0.28],
    [98, 1205, 332, 1.86, 0.13],
    [104, 563, 403, 1.54, 0.08],
    [110, 712, 447, 1.68, -0.14],
    [116, 1086, 513, 1.3, -0.08],
    [122, 1030, 660, 1.12, 0.1],
    [128, 934, 631, 1, 0.044],
    [134, 881, 535, 0.95, -0.035],
    [140, 802, 479, 0.97, 0.118],
    [150, 982, 418, 1.04, -0.01],
    [160, 870, 508, 1, 0.056],
    [170, 1014, 450, 1, 0.01],
    [180, 1000, 434, 1, 0.053],
    [194, 1008, 361, 1.29, 0.17],
  ]);
  cursor("GLM", "#ffe052", [
    [117, 154, -65, 1.22, 0.19],
    [122, 587, 130, 1.05, 0.12],
    [128, 693, 190, 1, 0.06],
    [134, 555, 218, 0.98, 0.14],
    [140, 451, 223, 1, -0.05],
    [150, 471, 187, 0.97, 0.02],
    [160, 461, 190, 1, 0.03],
    [170, 278, 216, 1.06, 0],
    [180, 274, 218, 1.05, 0.04],
    [194, 75, 56, 1.34, 0.22],
  ]);
  cursor("Qwen", "#bb7dff", [
    [117, 112, 934, 1.11, 0.04],
    [122, 186, 688, 1.18, 0.07],
    [128, 235, 714, 1.09, -0.068],
    [134, 327, 567, 1, 0.048],
    [140, 546, 369, 0.98, -0.056],
    [150, 430, 409, 0.98, 0.04],
    [160, 166, 392, 1, 0.06],
    [170, 162, 346, 1, 0],
    [180, 138, 344, 1, 0.022],
    [194, -109, 332, 1.37, 0.165],
  ]);
  cursor("MiniMax", "#ff6cab", [
    [125, 1310, -166, 1.22, -0.16],
    [128, 1010, 86, 1.05, -0.09],
    [134, 742, 171, 0.99, 0.09],
    [140, 747, 219, 0.93, -0.03],
    [150, 1024, 156, 1, -0.05],
    [160, 1092, 223, 0.98, 0.05],
    [170, 1095, 214, 1, 0.01],
    [180, 1060, 197, 1, 0.04],
    [194, 1249, 127, 1.34, 0.147],
  ]);
  cursor("GPT", "#e2eafe", [
    [136, 45, 874, 1, 0.1],
    [140, 207, 578, 1, 0.1],
    [150, 477, 579, 1, -0.05],
    [160, 291, 633, 1, 0.03],
    [170, 423, 650, 1, 0],
    [180, 403, 650, 1.02, 0.024],
    [194, 243, 818, 1.31, 0.04],
  ]);
  cursor("Gemma", "#3dfdae", [
    [139, 634, 873, 1.11, -0.77],
    [143, 986, 516, 1.05, 0.1],
    [150, 1166, 319, 1.02, 0.01],
    [160, 1041, 682, 1.02, 0.015],
    [170, 1053, 621, 1, 0.008],
    [180, 1045, 621, 1.01, 0.026],
    [194, 1067, 799, 1.23, 0.118],
  ]);
  cursor("Z.ai", "#84baff", [
    [147, 437, -114, 1.1, 0.15],
    [150, 488, 83, 0.93, 0.01],
    [160, 771, 334, 0.98, -0.13],
    [170, 509, 217, 1, 0],
    [180, 488, 206, 1, 0.025],
    [194, 358, 67, 1.3, 0.051],
  ]);
  if (f > 175) {
    const [xx, yy, s, r] = path([
      [175, 833, 886, 1, -0.36],
      [180, 700, 400, 0.98, -0.32],
      [186, 675, 353, 1.36, -0.09],
      [190, 634, 338, 1.86, -0.1],
      [194, 606, 202, 5.02, -0.26],
    ]);
    c.translate(xx, yy);
    c.scale(s, s);
    c.rotate(r);
    c.lineJoin = "round";
    c.shadowColor = "#ffb658";
    c.shadowBlur = 6 + 24 * smooth((f - 190) / 4);
    c.fillStyle = "#101116";
    c.strokeStyle = f > 192 ? "#ffe5b5" : "#eceefd";
    c.lineWidth = 4;
    const mouse = new Path2D("M0 0 L0 82 L15 66 L28 94 L44 87 L31 60 L57 60 Z");
    c.fill(mouse);
    c.stroke(mouse);
  }
  c.restore();
};
