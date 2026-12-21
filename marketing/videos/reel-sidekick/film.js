(() => {
  const c = document.querySelector("canvas").getContext("2d", { alpha: false }),
    imgs = {};
  const gold = "#ffcb81",
    white = "#faf9fd",
    names = [
      "GLM 5.3 Flash",
      "DeepSeek V4.1 Flash",
      "Kimi K2.5",
      "MiniMax M2.5",
      "Qwen3.5 Plus",
      "GPT OSS 120B",
    ];
  const clamp = (x) => Math.max(0, Math.min(x, 1)),
    ease = (x) => clamp(x) ** 2 * (3 - 2 * clamp(x)),
    out = (x) => 1 - (1 - clamp(x)) ** 4;
  function text(s, x, y, size, color = white, w = 540, align = "left") {
    c.fillStyle = color;
    c.font = w + " " + size + "px Inter";
    c.textAlign = align;
    c.textBaseline = "middle";
    c.letterSpacing = -size * 0.045 + "px";
    c.fillText(s, x, y);
  }
  function light(x, y, r, col, a) {
    c.save();
    c.globalAlpha *= a;
    let g = c.createRadialGradient(x, y, 0, x, y, r);
    g.addColorStop(0, col);
    g.addColorStop(1, col + "00");
    c.fillStyle = g;
    c.fillRect(x - r, y - r, 2 * r, 2 * r);
    c.restore();
  }
  function pointer(x, y, name, color, s = 1, angle = 0) {
    c.save();
    c.translate(x, y);
    c.rotate(angle);
    c.scale(s, s);
    c.shadowBlur = 27;
    c.shadowColor = color;
    c.fillStyle = color;
    const arrow = new Path2D("M0 0 L29 11 L17 16 L11 29Z");
    c.fill(arrow);
    c.fill(arrow);
    if (name) {
      c.font = "680 22px Inter";
      c.letterSpacing = "-1px";
      let width = c.measureText(name).width + 29;
      c.beginPath();
      c.roundRect(24, 22, width, 38, 19);
      c.fill();
      c.fill();
      c.shadowBlur = 0;
      text(name, 24 + width / 2, 41, 22, "#17111c", 690, "center");
    }
    c.restore();
  }
  function zoom(x, y, s, angle = 0) {
    c.translate(720, 405);
    c.rotate(angle);
    c.scale(s, s);
    c.translate(-x, -y);
  }
  const accent = "#afb3b6",
    amber = "#ffbc85",
    cyan = "#93e7ff",
    pink = "#ff86bf",
    mint = "#55e0c2",
    bg = "#101116";
  const layer = (fn) => {
    c.save();
    fn();
    c.restore();
  };
  const phase = (f, start, end) => clamp((f - start) / (end - start));
  function box(x, y, w, h, r, fill, edge) {
    c.beginPath();
    c.roundRect(x, y, w, h, r);
    c.fillStyle = fill;
    c.fill();
    if (edge) {
      c.strokeStyle = edge;
      c.lineWidth = 1.2;
      c.stroke();
    }
  }
  function line(points, color, width = 1, dash = []) {
    c.beginPath();
    points.forEach(([x, y]) => c.lineTo(x, y));
    c.lineWidth = width;
    c.strokeStyle = color;
    c.setLineDash(dash);
    c.stroke();
    c.setLineDash([]);
  }
  function mouse(x, y, s = 1, hand = false) {
    layer(() => {
      c.translate(x, y);
      c.scale(s, s);
      c.shadowBlur = 6;
      c.shadowColor = "#0009";
      c.lineJoin = "round";
      c.fillStyle = hand ? "white" : "#0e0e12";
      c.strokeStyle = hand ? "#08080b" : "#f1f1f4";
      c.lineWidth = 1.8;
      const p = new Path2D(
        hand
          ? "M0 17V2 Q3 -3 6 2 V12 Q10 8 12 13 Q16 10 18 15 Q24 12 24 19 L23 27 L19 34 H4 L-6 21 Q-7 16 -3 17 L1 21Z"
          : "M0 0 L0 27 L6 21 L11 31 L16 29 L11 18 L20 18 Z",
      );
      c.fill(p);
      c.stroke(p);
    });
  }
  function lockup(x, y, w) {
    let h = w * 0.145;
    light(x + h * 0.45, y + h * 0.34, h * 1.7, "#ff9944", 0.16);
    c.drawImage(imgs.mark, x - h * 0.18, y - h * 0.75, h * 1.5, h * 1.5);
    c.drawImage(imgs.word, x + h * 1.23, y - h * 0.5, w - h * 1.23, h);
  }
  function opening(f) {
    const p = ease(phase(f, 7, 17)),
      rise = out(phase(f, 0, 9)),
      exit = ease(phase(f, 44, 51));
    layer(() => {
      c.translate(-780 * p - exit * 1170, -80 * rise - 335 * p);
      c.rotate(-0.033 + 0.047 * p);
      box(-90, -100, 1180, 1730, 0, "#141415");
      light(501, 285, 633, "#4e4772", 0.22);
      c.drawImage(imgs.home, 820, 627, 1240, 312, 21, 348, 962, 242);
      c.drawImage(imgs.mark, 37, 93, 106, 106);
      text("Show your boss your AI chats.", 154, 143, 54, white, 480);
      text("Even this one?", 522, 239, 30, "#a5a6ad", 450, "center");
      text("Find me a job that pays $20k more.", 60, 401, 27, "#ebebef", 450);
      box(267, 634, 542, 107, 48, "#1b1b20", "#34343a");
      text("My Sidekick    ⌄", 539, 687, 33, white, 590, "center");
      text("Your last task", 529, 813, 25, "#a9a9b5", 500, "center");
      text("Compare remote roles", 529, 864, 31, white, 470, "center");
      layer(() => {
        c.shadowColor = "#000a";
        c.shadowBlur = 35;
        box(122, 275, 540, 222, 22, "#1c1c23");
      });
      text("Choose a model for this step.", 152, 331, 27, "#c7c7cf", 460);
      line(
        [
          [138, 375],
          [642, 375],
        ],
        "#34343e",
      );
      text("Model", 151, 430, 33);
      text("Standard   ›", 466, 430, 30);
      box(1055, 0, 120, 1640, 0, "#15141c", "#33333d");
      for (let i = 0; i < 9; i++) {
        let y = 100 + i * 107;
        box(1096, y, 34, 32, 8, "#20212a", "#7f8293");
        line(
          [
            [1102, y + 20],
            [1113, y + 10],
            [1123, y + 23],
          ],
          "#a2a3b2",
          2,
        );
      }
      for (let i = 0; i < 7; i++) {
        let x = 1202 + i * 83,
          y = 92 + (i === 2 ? 121 : 0) + Math.sin(i * 1.8) * 142;
        box(x, y, 52, 220 + (i % 3) * 51, 7, i % 3 ? "#ee304f" : "#0da48a");
      }
      line(
        [
          [1183, 460],
          [1282, 318],
          [1367, 298],
          [1474, 389],
          [1637, 425],
        ],
        "#6276cb",
        9,
      );
      const a = out(phase(f, 6, 13));
      if (a) {
        c.globalAlpha = a;
        c.shadowBlur = 55;
        c.shadowColor = "#000b";
        const y = 417 + 42 * ease(phase(f, 17, 28));
        c.drawImage(imgs.picker, 1080, y, 643, 819);
        c.shadowBlur = 0;
        layer(() => {
          c.beginPath();
          c.rect(1084, y + 107, 632, 698);
          c.clip();
          const off = -365 * ease(phase(f, 25, 40));
          box(1082, y + 100, 640, 750, 0, "#181a1b");
          let all = [
            "Standard",
            "GLM 5.3 Flash",
            "DeepSeek V4.1 Flash",
            "Kimi K2.5",
            "MiniMax M2.5",
            "Qwen3.5 Plus",
            "GPT OSS 120B",
            "Gemma 3",
            "Mistral Large",
            "Llama 4",
            "Qwen3 Coder",
            "DeepSeek R1",
          ];
          all.forEach((s, i) => {
            let yy = y + 148 + i * 82 + off;
            if (i === 2 || i === 6) box(1097, yy - 35, 602, 74, 14, "#25272b");
            text(s, 1115, yy, 31, white, 480);
            if (i === 2 || i === 3) {
              let x = 1130 + c.measureText(s).width;
              box(x, yy - 16, 68, 31, 6, "#163a31");
              text("NEW", x + 8, yy, 20, mint, 670);
            }
            text(i % 3 ? "Off" : "High", 1626, yy, 23, "#a9aab4");
          });
        });
        c.globalAlpha = 1;
      }
      mouse(
        413 + 923 * p + 119 * ease(phase(f, 16, 31)),
        526 - 46 * rise + 428 * p + 48 * Math.sin(f * 0.18),
        1.46,
        true,
      );
    });
  }
  function spark(f) {
    const p = phase(f, 197, 216),
      z = 5 + 23 * ease(p * 1.6) + 1340 * p ** 9;
    layer(() => {
      c.translate(720, 405);
      c.rotate(0.06 * Math.sin(f));
      light(0, 0, 380 + z, "#ff721b", 0.48);
      c.shadowColor = "#ff913a";
      c.shadowBlur = 35;
      c.fillStyle = "#ffba4c";
      c.beginPath();
      c.moveTo(0, -z * 1.4);
      c.lineTo(z, 0);
      c.lineTo(0, z * 1.4);
      c.lineTo(-z, 0);
      c.fill();
      light(0, 0, z * 1.43, "#fffcd5", 0.95);
      c.scale(1, 0.018);
      light(0, 0, 450, "#ffb954", 0.85);
    });
    if (f > 207)
      layer(() => {
        let a = ease(phase(f, 208, 218)),
          size = 1920 - 1660 * a;
        c.translate(720, 405 - 760 * (1 - a));
        c.rotate((1 - a) * 0.53);
        c.drawImage(imgs.mark, -size / 2, -size / 2, size, size);
      });
  }
  function titles(f) {
    const p = out(phase(f, 217, 230)),
      move = ease(phase(f, 260, 276));
    layer(() => {
      zoom(720 + 457 * move, 405 + 5 * move, 1 + 1.23 * move);
      lockup(94 + 310 * (1 - p), 115 + 123 * (1 - p), 190 + 265 * (1 - p));
      const x = 94;
      c.globalAlpha = p;
      text("All your AI models.", x, 385, 65, white, 540);
      c.globalAlpha = out(phase(f, 237, 247));
      text("One private chat.", x, 466, 65, white, 540);
      let pos = 1 + 11 * (1 - out(phase(f, 221, 274)));
      for (let j = -5; j < 18; j++) {
        let y = (j - pos) * 82;
        if (Math.abs(y) > 425) continue;
        c.globalAlpha = p * clamp(1 - Math.abs(y) / 400) ** 1.5;
        text(
          names[(j + 7) % 6],
          912,
          409 + y,
          54,
          Math.abs(y) < 37 ? gold : "#c9c7d0",
          515,
        );
      }
      if (f >= 262)
        mouse(1529 - 259 * ease(phase(f, 262, 273)), 451 - 40 * move, 0.8);
    });
  }
  function privacy(f) {
    let a = out(phase(f, 281, 292)),
      exit = ease(phase(f, 329, 342));
    layer(() => {
      c.globalAlpha = a * (1 - exit);
      c.translate(0, 159 * (1 - a) - 46 * exit);
      text("Your chats are encrypted", 720, 348, 71, white, 515, "center");
      let words = ["before", " cloud storage."];
      c.font = "680 75px Inter";
      c.letterSpacing = "-3.375px";
      let w = c.measureText(words.join("")).width;
      let x = 720 - w / 2;
      text(words[0], x, 445, 75, gold, 680);
      let l = c.measureText(words[0]).width;
      text(words[1], x + l, 445, 75, white, 680);
      c.fillStyle = gold;
      c.fillRect(x, 493, l * out(phase(f, 293, 310)), 3);
    });
    pointer(
      950 + 346 * Math.cos((f - 280) * 0.107),
      510 + 52 * Math.sin(f * 0.24),
      "Kimi",
      amber,
      1.04,
      -0.11,
    );
  }
  function caption(model, copy, opacity) {
    layer(() => {
      c.globalAlpha = clamp(opacity);
      let g = c.createLinearGradient(0, 490, 0, 809);
      g.addColorStop(0, "#0a0a1000");
      g.addColorStop(0.64, "#0a0a10e0");
      g.addColorStop(1, "#0a0a10fc");
      c.fillStyle = g;
      c.fillRect(0, 490, 1440, 320);
      text(model, 71, 609, 39, gold, 520);
      text(copy, 71, 663, 56, white, 650);
      lockup(70, 738, 127);
    });
  }
  function chrome(title) {
    box(0, 0, 1440, 56, 0, "#17171e");
    lockup(47, 28, 118);
    text(title, 217, 28, 17, white, 550);
    text(
      "Overview       Skills       Pay ranges       Locations       Shortlist",
      505,
      28,
      16,
      "#c4c6cf",
    );
    box(1280, 9, 131, 37, 9, "#292a33");
    text("Sidekick   ⌄", 1297, 28, 16);
    box(0, 56, 54, 754, 0, "#15161b");
    for (let i = 0; i < 12; i++) {
      let y = 88 + i * 54;
      box(16, y - 9, 19, 18, 4, i === 1 ? "#e7e7ef" : "#1c1d23", "#848494");
      line(
        [
          [19, y + 3],
          [26, y - 3],
          [32, y + 2],
        ],
        "#a4a5b0",
        1.5,
      );
    }
  }
  const codeShots = [
    [
      "Salary map",
      "Kimi K2.5",
      "Kimi",
      amber,
      "Visualizing pay ranges",
      [
        "const jobs = await searchJobs({",
        '  title: "Product Designer", remote: true,',
        "  minSalary: currentPay + 20000",
        "});",
        "",
        "const ranges = jobs.filter(job => job.salary);",
        'const cities = groupBy(ranges, "city");',
        "const matrix = cities.map(city => {",
        "  return levels.map(level => {",
        "    const roles = city.filter(job => job.level === level);",
        "    const offers = roles.map(job => job.salary.max);",
        "    return percentile(offers, 75);",
        "  });",
        "});",
        "renderSurface(matrix, { rows: 16, columns: 16 });",
      ],
    ],
    [
      "Role match",
      "DeepSeek V4.1 Flash",
      "DeepSeek",
      cyan,
      "Matching my CV",
      [
        'const profile = await readDocument("CV.pdf");',
        "const skills = extractSkills(profile);",
        "const candidates = jobs.filter(job => job.remote);",
        "const matches = candidates.map(job => {",
        "  const requirements = job.skills;",
        "  const shared = overlap(skills, requirements);",
        "  const fit = weightedScore(shared, requirements);",
        "  return { title: job.title, fit, salary: job.salary };",
        "});",
        "matches.sort((a, b) => b.fit - a.fit);",
        "compareSkills(profile, matches[0]);",
      ],
    ],
    [
      "Offer analysis",
      "MiniMax M2.5",
      "MiniMax",
      pink,
      "Comparing compensation",
      [
        "const target = currentPay + 20000;",
        "const offers = matches.map(role => {",
        "  const base = role.salary.min;",
        "  const bonus = role.bonus ?? 0;",
        "  const commute = annualTravelCost(role.location);",
        "  const total = base + bonus - commute;",
        "  return { role, total, delta: total - target };",
        "});",
        "const shortlist = offers.filter(job => job.delta >= 0);",
        "shortlist.sort((a,b) => b.total - a.total);",
        "highlight(shortlist[0]);",
      ],
    ],
  ];
  function codeShot(f, i) {
    const [title, model, short, color, label, rows] = codeShots[i],
      start = [339, 580, 800][i],
      end = [394, 634, 857][i];
    let p = phase(f, start, end),
      arrive = out(p / 0.35),
      press = ease((p - 0.74) / 0.22),
      count = rows.length * clamp((p - 0.04) / 0.76);

    layer(() => {
      zoom(
        366 + 144 * arrive - 162 * press,
        160 + 107 * arrive - 165 * press,
        2.52 - 1.24 * arrive + 1.29 * press,
        -0.035 + 0.062 * p,
      );
      box(-500, -600, 3200, 2100, 0, bg);
      chrome("My job search");
      box(56, 58, 1500, 71, 0, "#131419", "#303039");
      text(title, 91, 93, 23, white, 620);
      box(295, 73, 102, 40, 7, press > 0.95 ? "#a1a2a6" : "#e5e6ee");
      text("▶  Run", 310, 94, 22, "#13131a", 680);
      text("＋       ◫       ☆        ···", 433, 94, 23, "#c5c6ce");
      c.beginPath();
      c.rect(50, 130, 1480, 695);
      c.clip();
      const current = Math.min(rows.length - 1, Math.floor(count));
      c.translate(0, -Math.max(0, current - 10) * 33);
      for (let j = 0; j <= current; j++) {
        const y = 168 + j * 33;
        if (j === current) box(132, y - 15, 1300, 32, 0, "#16244b");
        text(j + 1 + "", 104, y, 17, "#898b98", 475, "right");
        let xx = 138;
        for (let token of rows[j]
          .slice(0, Math.ceil(rows[j].length * clamp(count - j)))
          .split(
            /("[^"]*"|const|await|return|true|\d+|=>|\b[A-Za-z]+(?=\())/,
          )) {
          c.font = "500 18px Mono";
          c.textAlign = "left";
          c.letterSpacing = "0px";
          c.fillStyle = /^"/.test(token)
            ? "#a4d3a9"
            : /^(const|await|return|true|=>)$/.test(token)
              ? "#df88a4"
              : /^\d+$/.test(token)
                ? "#ffbf78"
                : /^\w+$/.test(token)
                  ? "#8bc5ff"
                  : "#c8c9d4";
          c.fillText(token, xx, y);
          xx += c.measureText(token).width;
        }
        if (j === current) {
          c.fillStyle = color;
          c.fillRect(xx + 3, y - 14, 2.5, 29);
        }
      }
    });
    caption(model, label, out(p / 0.2) * (1 - press));
    let x = 736 + 196 * Math.cos(p * 8),
      y = 341 + p * 154;
    pointer(
      x * (1 - press) + 723 * press,
      y * (1 - press) + 382 * press,
      short,
      color,
      0.77,
      0.13 * Math.sin(f * 0.2),
    );
  }
  function grid() {
    box(0, 0, 1440, 810, 0, bg);
    for (let i = 0; i < 16; i++) {
      line(
        [
          [0, 62 * i],
          [1440, 62 * i],
        ],
        "#21212a",
      );
      line(
        [
          [96 * i, 0],
          [96 * i, 810],
        ],
        "#1b1b22",
      );
    }
  }
  function surface(f) {
    const p = phase(f, 394, 457),
      q = phase(f, 456, 527),
      flat = ease(phase(f, 477, 524)),
      tiles = f >= 456,
      angle = tiles ? -0.5 * (1 - flat) : 2.51 * p - 1.67;
    const fall = ease(phase(f, 534, 546)),
      punch = ease(phase(f, 546, 559)),
      rise = out(phase(f, 394, 418));
    grid();
    if (f < 456) chrome("Salary map     /     256 roles");
    layer(() => {
      const s = tiles
        ? 1.03 + out(q) * 1.3 + 0.29 * flat - 1.81 * fall + 7 * punch
        : 0.45 + 0.3 * rise + 0.23 * ease(phase(f, 440, 456));
      zoom(
        tiles ? 720 - 258 * flat + 260 * fall : 635,
        tiles ? 413 + 145 * flat - 149 * fall : 390,
        s,
      );
      function pt(i, j, height = 0) {
        let x = (i - 8) * 76,
          y = (j - 8) * 52;
        let z = x * Math.sin(angle) + y * Math.cos(angle),
          k = 1 / (1 - z * (1 - flat) * 0.00032);
        return [
          720 + (x * Math.cos(angle) - y * Math.sin(angle)) * k,
          411 + (z * (tiles ? 0.54 + 0.46 * flat : 0.46) - height) * k,
        ];
      }
      function val(i, j) {
        return (
          73 +
          14 * Math.sin(i * 0.65 + j * 0.38 + 1) +
          7 * Math.cos(j * 2.7 + i * 1.14) +
          3 * Math.sin(i * j * 0.6)
        );
      }
      function patch(points, fill, edge, width = 0.6) {
        c.beginPath();
        points.forEach((v) => c.lineTo(...v));
        c.closePath();
        c.fillStyle = fill;
        c.fill();
        c.lineWidth = width;
        c.strokeStyle = edge;
        c.stroke();
      }
      if (!tiles) {
        let point = (i, j) => pt(i, j, (val(i, j) - 72) * 6 * rise);
        for (let j = 31; j >= 0; j--)
          for (let i = 31; i >= 0; i--) {
            let vs = [
              point(i * 0.5, j * 0.5),
              point(i * 0.5 + 0.5, j * 0.5),
              point(i * 0.5 + 0.5, j * 0.5 + 0.5),
              point(i * 0.5, j * 0.5 + 0.5),
            ];
            patch(vs, "#22232c55", "#e3e1e9aa", 0.87);
          }
      } else {
        for (let j = 0; j < 16; j++)
          for (let i = 15; i >= 0; i--) {
            let hot = (i === 4 || i === 5) && j === 10;
            let a = out((f - 455 - 0.89 * (15 - i) - 0.8 * j) / 16),
              v = hot ? 93.1 : val(i, j) * 0.91;
            let h = (1 - flat) * ((v - 58) * 0.71 + 31 * Math.sin(a * Math.PI));
            const quad = (z) =>
              [
                [i + 0.024, j + 0.03],
                [i + 0.976, j + 0.03],
                [i + 0.976, j + 0.97],
                [i + 0.024, j + 0.97],
              ].map(([x, y]) => pt(x, y, z));
            let top = quad(h),
              low = quad(h - 12 * (1 - flat));
            let lit = a > 0.07 && a < 0.995;
            patch(
              [top[2], low[2], low[3], top[3]],
              lit ? "#775133" : "#161519",
              "#09090b",
            );
            patch([top[1], low[1], low[2], top[2]], "#232128", "#101019");
            let l = 22 + Math.round(a * (v - 32) * 0.74);
            patch(
              top,
              hot && flat > 0.7
                ? gold
                : "rgb(" + l + "," + l + "," + (l + 8) + ")",
              lit ? "#ffcd94" : "#45434a",
              lit ? 1 : 0.52,
            );
            if (a > 0)
              layer(() => {
                let [x, y] = pt(i + 0.5, j + 0.5, h);
                c.translate(x, y);
                c.transform(
                  (top[1][0] - top[0][0]) / 73,
                  (top[1][1] - top[0][1]) / 73,
                  (top[3][0] - top[0][0]) / 49,
                  (top[3][1] - top[0][1]) / 49,
                  0,
                  0,
                );
                c.globalAlpha = a;
                text(
                  v.toFixed(1) + "%",
                  0,
                  0,
                  18,
                  hot && flat > 0.7 ? "#161213" : white,
                  585,
                  "center",
                );
              });
          }
      }
    });
    if (!tiles)
      caption(
        names[2],
        "256 roles in 3D",
        rise * (1 - ease(phase(f, 436, 449))),
      );
  }
  function selectModel(f, second) {
    let d = f - (second ? 779 : 558),
      s = second ? 1.65 : 1.04 + 4.3 * (1 - out(d / 10));
    let y = second ? 273 : 173;
    layer(() => {
      zoom(131, y, s * 3.03, -0.01);
      c.drawImage(second ? imgs.alt : imgs.picker, 0, 0, 328, 418);
      mouse(96 + 26 * ease(d / 15), y + 23 - 20 * ease(d / 16), 0.5, true);
    });
  }
  function tag(s, x, y, col) {
    c.font = "580 17px Inter";
    c.letterSpacing = "-.5px";
    let w = c.measureText(s).width + 18;
    box(x - w / 2, y - 15, w, 30, 4, col);
    text(s, x, y, 17, "#101117", 600, "center");
  }
  function payChart(f) {
    const y = [
      174, 163, 116, 132, 161, 188, 216, 248, 283, 322, 340, 315, 309, 293, 318,
      346, 363, 386, 435, 452, 393, 428, 451, 466, 511, 543, 471, 412, 363, 340,
      360, 382, 421, 382, 371, 419, 443, 407, 393, 406,
    ];
    const x = (i) => 58 + i * 33;
    const keys = [
      [854, 410, 222, 1.1],
      [873, 599, 401, 1.92],
      [894, 729, 442, 2.38],
      [916, 786, 450, 2.72],
      [938, 861, 526, 3.54],
      [955, 945, 357, 2.9],
      [977, 720, 405, 1],
      [989, 720, 405, 1],
      [1006, 1166, 517, 1.96],
      [1073, 1144, 544, 1.87],
      [1081, 1143, 604, 1.81],
      [1094, 1153, 306, 2.06],
      [1112, 720, 405, 1],
    ];
    let j = 0;
    while (j < keys.length - 2 && f > keys[j + 1][0]) j++;
    let a = keys[j],
      b = keys[j + 1],
      p = ease(phase(f, a[0], b[0])),
      n = (i) => a[i] + (b[i] - a[i]) * p;
    layer(() => {
      zoom(n(1), n(2), n(3));
      grid();
      chrome("Compensation   /   Remote roles");
      text("Annual pay", 87, 100, 21, white, 560);
      for (let i = 0; i < 10; i++)
        text(
          "$" + (124 - i * 6) + ",000",
          1413,
          127 + i * 66,
          14,
          "#93939f",
          490,
          "right",
        );
      let start = x(17),
        end = x(29),
        u = out(phase(f, 867, 893));
      if (f > 890) {
        c.fillStyle = "#ff477117";
        c.fillRect(start, 389, (end - start) * out(phase(f, 890, 943)), 173);
      }
      line(
        [
          [x(9), 389],
          [x(9) + (start - x(9)) * u, 389],
        ],
        gold,
        2,
      );
      line(
        [
          [start, 389],
          [start + (end - start) * ease(phase(f, 887, 946)), 389],
        ],
        gold,
        1.8,
        [6, 5],
      );
      if (f >= 947)
        line(
          [
            [end, 389],
            [end + 142 * out(phase(f, 947, 962)), 389],
          ],
          mint,
          2,
        );
      let [gx, gy] = [x(9) + (start - x(9)) * u, 389];
      light(gx, gy, 55, "#ffb74c", 0.66);
      box(gx - 3, gy - 3, 6, 6, 3, gold);
      for (let i = 1; i < 39; i++) {
        const color = y[i] < 389 ? "#0caa94" : "#f32c54",
          h = 20 + 42 * Math.abs(Math.sin(i * 1.4));
        box(x(i) - 10, y[i] - h / 2, 20, h, 5, color);
      }
      for (let [i, dy, s, col, at] of [
        [9, 92, "Target · $100k", gold, 873],
        [17, 105, "Below target", pink, 894],
        [20, -85, "No bonus", gold, 907],
        [25, 62, "$8k short", white, 928],
        [29, -73, "$102k total", mint, 949],
      ]) {
        if (f < at) continue;
        if (f >= 990) continue;
        let z = out(phase(f, at, at + 6)),
          cy = y[i] + dy * z;
        line(
          [
            [x(i), y[i]],
            [x(i), cy],
          ],
          col,
          1.4,
          [3, 3],
        );
        light(x(i), y[i], 37, col, 0.39);
        box(x(i) - 4, y[i] - 4, 8, 8, 4, col);
        layer(() => {
          c.globalAlpha = z;
          tag(s, x(i), cy, col);
        });
      }
      if (f > 989) {
        for (let [label, value, yy, col, at] of [
          ["Offer", "$102,000    Remote", 491, mint, 990],
          ["Private", "Current employer", 615, "#ff5275", 1067],
          ["Shared", "CV + cover letter", 248, mint, 1080],
        ]) {
          if (f < at) continue;
          let a = out((f - at) / 11);
          let l = 1300 - 373 * a;
          line(
            [
              [0, yy],
              [l, yy],
            ],
            col,
            1.1,
            [7, 6],
          );
          layer(() => {
            c.globalAlpha = a;
            box(l, yy - 17, 385, 34, 6, "#12151c", col);
            box(l, yy - 17, 89, 34, 6, col);
            text(label, l + 44, yy, 17, "#091211", 660, "center");
            text(value, l + 105, yy, 18, white);
            text("×", l + 361, yy, 21, accent);
          });
        }
      }
    });
    if (f < 880) {
      pointer(657, 303, "MiniMax", pink, 0.83);
      caption(names[3], "Comparing compensation", 1 - ease(phase(f, 864, 879)));
    }
    if (f > 990 && f < 1019)
      caption(
        "Sidekick",
        "Review before sending",
        1 - ease(phase(f, 1007, 1019)),
      );
    if (f >= 1008 && f < 1072) approve(f);
  }
  function approve(f) {
    const a = out(phase(f, 1008, 1022)) * (1 - ease(phase(f, 1062, 1072))),
      z = ease(phase(f, 1035, 1050)) * (1 - ease(phase(f, 1053, 1063)));
    layer(() => {
      c.globalAlpha = a;
      box(0, 0, 1440, 810, 0, "#0009");
      zoom(
        720 + 389 * z,
        405 + 218 * z,
        0.82 + 0.18 * a + 1.24 * z,
        -0.024 * z,
      );
      c.shadowBlur = 65;
      c.shadowColor = "#0009";
      box(186, 102, 1068, 608, 31, "#15161b", "#35353c");
      c.shadowBlur = 0;
      text("Share your application?", 225, 182, 38, white, 560);
      box(1017, 150, 194, 61, 31, "#15161b", "#42434c");
      text("●  Sidekick", 1043, 182, 26, cyan);
      for (let [x, y, label, value] of [
        [228, 255, "Role", "Product designer"],
        [737, 255, "Annual pay", "$102,000"],
        [228, 380, "Share", "CV + cover letter"],
        [737, 380, "Keep private", "Current employer"],
      ]) {
        text(label, x, y, 27, "#b1afb8", 450);
        text(
          value,
          x,
          y + 47,
          34,
          label === "Keep private" ? "#ff5269" : white,
          530,
        );
      }
      line(
        [
          [228, 489],
          [228, 542],
        ],
        "#73747e",
        4,
      );
      text(
        "Send these two files to the recruiter?",
        255,
        516,
        31,
        "#dbdae0",
        450,
      );
      if (f < 1054) {
        text("Reject", 262, 635, 30);
        text("1:58 left", 834, 635, 27, "#96959d");
        box(993, 589, 215, 88, 14, f >= 1051 ? "#a6a6af" : "#eaeaed");
        text("Approve", 1101, 633, 31, "#14151c", 600, "center");
        mouse(
          690 + 411 * ease(phase(f, 1021, 1047)),
          722 - 78 * ease(phase(f, 1021, 1047)),
          1.44,
          f > 1037,
        );
      } else text("✓   Approved. Sending two files.", 238, 636, 32, mint, 500);
    });
  }
  function frame(t) {
    const f = t * 30;
    c.setTransform(4 / 3, 0, 0, 4 / 3, 0, 0);
    c.letterSpacing = "0px";
    c.fillStyle = "#08070c";
    c.fillRect(0, 0, 1440, 810);
    light(42, 0, 870, "#21515b", 0.15);
    light(1228, 890, 1024, "#532256", 0.075);
    layer(() => {
      if (f < 47) opening(f);
      else if (f < 198) {
        let mag = 1 + Math.pow(phase(f, 194, 197), 2) * 13;
        zoom(667, 349, mag);
        c.translate(667 - 720, 349 - 405);
        hero(c, Math.min(t, 194 / 30));
        if (f < 51)
          layer(() => {
            c.globalAlpha = clamp(1 - (f - 46) / 5);
            opening(f);
          });
      } else if (f < 217) spark(f);
      else if (f < 282) titles(f);
      else if (f < 339) privacy(f);
      else if (f < 394) codeShot(f, 0);
      else if (f < 558) surface(f);
      else if (f < 580) selectModel(f, false);
      else if (f < 633) codeShot(f, 1);
      else if (f < 779) {
        compare(c, t);
        if (f > 753) chrome("Role comparison");
        if (f < 714)
          caption(names[1], "Comparing 64 roles", 1 - ease(phase(f, 702, 714)));
      } else if (f < 800) selectModel(f, true);
      else if (f < 854) codeShot(f, 2);
      else if (f < 1126) {
        let whip = ease(phase(f, 1116, 1126));
        zoom(720 - 705 * whip, 405 + 370 * whip, 1 + 1.5 * whip);
        c.globalAlpha = 1 - whip;
        payChart(f);
      } else {
        let a = out(phase(f, 1124, 1136));
        layer(() => {
          zoom(720, 405, 0.67 + 0.33 * a);
          c.globalAlpha = a;
          lockup(433, 378, 574);
          c.globalAlpha = out(phase(f, 1130, 1148));
          text("chuk.chat", 720, 505, 39, white, 460, "center");
        });
      }
    });
  }
  // Integrate a short shutter only on the fast camera moves.
  const accum = document.createElement("canvas");
  accum.width = 1920;
  accum.height = 1080;
  const blend = accum.getContext("2d", { alpha: false });
  function draw(t) {
    const f = t * 30;
    const moving = [
      [9, 17],
      [27, 38],
      [45, 52],
      [192, 197],
      [212, 220],
      [265, 274],
      [281, 286],
      [337, 346],
      [388, 394],
      [537, 566],
      [578, 585],
      [629, 638],
      [701, 709],
      [750, 758],
      [778, 784],
      [798, 804],
      [854, 862],
      [966, 975],
      [1038, 1048],
      [1055, 1061],
      [1117, 1126],
    ].some(([lo, hi]) => f >= lo && f < hi);
    if (!moving) {
      frame(t);
      return;
    }
    for (let k = 0; k < 5; k++) {
      frame(t - k * 0.0021);
      blend.globalAlpha = 1 / (k + 1);
      blend.drawImage(c.canvas, 0, 0);
    }
    c.setTransform(1, 0, 0, 1, 0, 0);
    c.drawImage(accum, 0, 0);
  }
  window.draw = draw;
  window.ready = Promise.all([
    document.fonts.load("550 60px Inter"),
    document.fonts.load("500 18px Mono"),
    ...Object.entries({
      mark: "capture/logo.svg",
      word: "capture/wordmark.svg",
      home: "capture/home0.png",
      picker: "capture/picker2.png",
      alt: "capture/picker4.png",
    }).map(async ([id, url]) => {
      let img = (imgs[id] = new Image());
      img.src = url;
      await img.decode();
    }),
  ]).then(() => {
    let clock = { t: 0 };
    window.__timelines = {
      sidekick: gsap
        .timeline({ paused: true })
        .to(clock, {
          duration: 1207 / 30,
          t: 1207 / 30,
          ease: "none",
          onUpdate: () => draw(clock.t),
        }),
    };
    draw(0);
  });
})();
