/* Mist. 30 fps. Camera keys and word changes are integer source accents. */
(() => {
  const c = document.querySelector("canvas").getContext("2d", { alpha: false });
  const W = 1920,
    H = 1080,
    PI = Math.PI,
    paper = "#f3f1e9",
    black = "#0c0d0e",
    acid = "#dbff30";
  const clamp = (x) => Math.min(1, Math.max(0, x)),
    out = (x) => 1 - (1 - clamp(x)) ** 4,
    ease = (x) => clamp(x) ** 2 * (3 - 2 * clamp(x));
  const mix = (x, y, n) => x + (y - x) * n;
  let f = 0;
  const time = (a, b) => clamp((f - a) / (b - a)),
    ramp = (a, b) => ease(time(a, b)),
    hit = (a, t = 4) => (f < a ? 0 : Math.exp(-(f - a) / t));
  const img = {},
    still = {};
  function layer(fn) {
    c.save();
    fn();
    c.restore();
  }
  function alpha(n, fn) {
    if (n > 0)
      layer(() => {
        c.globalAlpha *= clamp(n);
        fn();
      });
  }
  function camera(x, y, s, r, fn) {
    layer(() => {
      c.translate(960, 540);
      c.rotate(r);
      c.scale(s, s);
      c.translate(-x, -y);
      fn();
    });
  }
  function local(x, y, s, r, fn) {
    layer(() => {
      c.translate(x, y);
      c.rotate(r);
      c.scale(s, s);
      fn();
    });
  }
  function fill(color) {
    c.fillStyle = color;
    c.fillRect(-2400, -1800, 6800, 4600);
  }
  function rect(x, y, w, h, color, r = 0) {
    c.beginPath();
    c.roundRect(x, y, w, h, r);
    c.fillStyle = color;
    c.fill();
  }
  function dot(x, y, r, color) {
    c.beginPath();
    c.arc(x, y, r, 0, PI * 2);
    c.fillStyle = color;
    c.fill();
  }
  function draw(a, x, y, w, h) {
    const m = img[a] || still[a];
    h = h ?? (w * m.naturalHeight) / m.naturalWidth;
    c.drawImage(m, x - w / 2, y - h / 2, w, h);
  }
  function letter(
    s,
    x,
    y,
    size,
    color = paper,
    weight = 580,
    align = "center",
    face = "Inter",
  ) {
    c.fillStyle = color;
    c.textAlign = align;
    c.textBaseline = "middle";
    c.font = weight + " " + size + "px " + face;
    c.letterSpacing = (face === "Mono" ? 0 : -0.05 * size) + "px";
    c.fillText(s, x, y);
  }
  function display(
    s,
    x,
    y,
    h,
    color,
    scaleX = 1,
    align = "center",
    outline = false,
  ) {
    c.font = "400 300px Anton";
    c.letterSpacing = "-6px";
    c.textAlign = align;
    c.textBaseline = "alphabetic";
    let m = c.measureText(s),
      k = h / (m.actualBoundingBoxAscent + m.actualBoundingBoxDescent);
    layer(() => {
      c.translate(x, y);
      c.scale(k * scaleX, k);
      let yy = (m.actualBoundingBoxAscent - m.actualBoundingBoxDescent) / 2;
      if (outline) {
        c.strokeStyle = color;
        c.lineWidth = 2 / k;
        c.strokeText(s, 0, yy);
      } else {
        c.fillStyle = color;
        c.fillText(s, 0, yy);
      }
    });
  }
  function grad(x, y, u, v, cols) {
    let g = c.createLinearGradient(x, y, u, v);
    cols.forEach((v, i) => g.addColorStop(i / (cols.length - 1), v));
    return g;
  }
  function light(x, y, w, h, color, strength, r = 0) {
    alpha(strength, () =>
      local(x, y, 1, r, () => {
        c.scale(w, h);
        let g = c.createRadialGradient(0, 0, 0, 0, 0, 1);
        g.addColorStop(0, color);
        g.addColorStop(1, color + "00");
        c.fillStyle = g;
        c.fillRect(-1, -1, 2, 2);
      }),
    );
  }
  function texture(level) {
    layer(() => {
      c.globalAlpha = level;
      c.globalCompositeOperation = "overlay";
      c.translate(-((f * 193) % 640), -((f * 93) % 640));
      c.fillStyle = c.createPattern(img.grain, "repeat");
      c.fillRect(0, 0, 2600, 1800);
    });
  }
  function logo(x, y, w, color = paper) {
    layer(() => {
      if (color === black) c.filter = "brightness(.04)";
      draw("logo", x, y, w);
    });
  }
  function mark(x, y, size, color = paper) {
    logo(x, y, size, color);
    letter(
      "Chuk Chat",
      x + size * 0.87,
      y + size * 0.035,
      size * 0.79,
      color,
      620,
      "left",
    );
  }
  function stroke(x, y, w, amount, color) {
    layer(() => {
      c.translate(x, y);
      c.rotate(-0.045);
      c.scale(amount, 1);
      c.beginPath();
      c.moveTo(0, 4);
      c.quadraticCurveTo(0.4 * w, -18, w, 2);
      c.lineTo(w - 37, 12);
      c.quadraticCurveTo(w * 0.5, -3, 5, 21);
      c.fillStyle = color;
      c.fill();
    });
  }
  function hook() {
    fill(black);
    const base = f < 12 ? 0 : f < 23 ? 12 : 23;
    const bounce = hit(base);
    mark(115, 99, 51);
    const dx = out(time(0, 7));
    camera(960, 540, 1 + 0.04 * bounce + 0.002 * f, 0, () => {
      if (f < 23) {
        display("NOTHING", 960, 431, 312, paper, 0.97);
        if (f >= 12) display("TO HIDE?", 960, 748, 223, acid, 0.98);
        else {
          rect(289 + 1338 * dx, 252, 11, 365, acid);
        }
      } else {
        display("NOTHING", 960, 271, 137, "#686963");
        display("TO HIDE?", 960, 571, 347, paper, 0.78);
        stroke(577, 824, 790, out(time(23, 32)), acid);
      }
    });
    if (f >= 44) rect(0, 0, W, H * ramp(43, 46), acid);
  }
  function dare() {
    fill(acid);
    mark(115, 99, 51, black);
    const p = out(time(46, 53)),
      jump = hit(62);
    camera(960, 540, 1 + jump * 0.087, 0.02 * (1 - p), () => {
      display("POST YOUR", 960, 369 + (1 - p) * 280, 238, black);
      if (f >= 62) display("AI CHATS.", 960, 705, 325, black, 0.94);
    });
  }
  function chat() {
    const p = out(time(80, 96)),
      hide = ramp(108, 118);
    fill("#111214");
    camera(960, 540, 1.56 - 0.55 * p + hide * 0.76, 0.025 * (1 - p), () => {
      let lines = [
        "I can’t tell my boss yet.",
        "How much rent can I afford?",
        "Can I afford to go freelance?",
        "Do I have enough saved?",
        "What if this goes wrong?",
      ];
      for (let i = 0; i < 5; i++) {
        let active = i === 2,
          x = 960 + (i % 2 ? 54 : -54) * (1 - active),
          y = 542 + (i - 2) * 213 + 710 * (1 - p);
        alpha(active ? 1 : 0.33, () => {
          rect(
            x - 658,
            y - 88,
            1316,
            176,
            active ? paper : "#383838",
            [89, 89, 22, 89],
          );
          letter(lines[i], x, y, active ? 85 : 71, active ? black : paper, 530);
          if (hide) rect(x - 611, y - 50, 1222 * hide, 100, black);
        });
      }
    });
  }
  function lock() {
    const p = out(time(118, 141)),
      slam = hit(145, 3),
      push = ramp(179, 197);
    fill(black);
    light(1355, 561, 960, 900, "#4e5867", 0.58);
    light(1520, 935, 687, 86, "#000000", 0.96);
    const q = out(time(145, 154));
    let size = 1020 + 620 * (1 - p) + 115 * slam + 4100 * push;
    const x = 1412 - 438 * (1 - p) - 423 * push;
    if (f < 145) {
      display("PRIVATE", 130, 522, 226, paper, 0.99, "left");
    } else {
      alpha(1 - push, () => {
        display("ENCRYPTED", 121, 367 + 21 * (1 - q), 190, paper, 0.88, "left");
        display("ON DEVICE.", 121, 599, 190, acid, 0.88, "left");
        letter("Before cloud storage.", 128, 797, 57, "#e1e2e4", 510, "left");
      });
    }
    layer(() => {
      c.translate(x, 539 + 110 * (1 - p) + 14 * slam - 998 * push);
      c.rotate(-0.074 * (1 - p) - 0.022 * slam);
      draw("lock", 0, 0, size, size);
    });
    light(x, 469, 800, 4, "#e4faff", slam);
    light(x, 469, 720, 240, "#acddff", 0.42 * slam);
  }
  const marks = [
    "deepseek",
    "qwen",
    "mistral",
    "moonshot",
    "openai",
    "zai",
    "meta",
    "minimax",
    "google",
  ];
  const palette = [
    "#3854ed",
    "#8359ed",
    "#ff7437",
    "#eeeee9",
    "#efefe7",
    "#f2f2ef",
    "#1e83ea",
    "#ff385b",
    "#dde9fb",
  ];
  function brandTile(i, x, y, s, r, turn = 0) {
    local(x, y, s / 340, r, () => {
      c.transform(Math.cos(turn), Math.sin(turn) * 0.12, 0, 1, 0, 0);
      const edge = grad(-210, -99, 150, 122, [
        "#32333a",
        "#eeeeef",
        "#383940",
        "#777985",
        "#27272a",
      ]);
      c.shadowBlur = 41;
      c.shadowOffsetY = 31;
      c.shadowColor = "#030616a0";
      rect(-170, -156, 340, 344, edge, 76);
      c.shadowBlur = 0;
      c.shadowOffsetY = 0;
      rect(
        -170,
        -170,
        340,
        340,
        grad(-160, -156, 144, 177, [
          "#d5d8e3",
          "#292a34",
          "#adacb2",
          "#535561",
        ]),
        75,
      );
      rect(
        -166,
        -166,
        332,
        332,
        grad(-42, -155, 132, 165, ["#262830", "#0f1013", "#17181d"]),
        72,
      );
      draw(marks[i], 0, 0, 181, 181);
      light(-75, -157, 86, 5, "#ffffff", 0.72, -0.08);
    });
  }
  function models() {
    const p = out(time(196, 207));
    fill(black);
    light(1065, 1220, 1470, 921, "#263554", 0.7);
    if (f < 242) {
      const n = f < 205 ? 0 : f < 215 ? 1 : f < 224 ? 2 : f < 238 ? 3 : 4;
      const a =
        f < 205 ? 196 : f < 215 ? 205 : f < 224 ? 215 : f < 238 ? 224 : 238;
      let sc = 1 + 0.12 * hit(a, 2.1);
      let name = ["DEEPSEEK", "QWEN", "MISTRAL", "KIMI", "GPT-OSS"][n];
      let tint = palette[n];
      const u = f - a,
        amt = out(u / 5);
      light(960, 1020, 1100, 500, tint, 0.27);
      const x = 960 + 96 * (1 - amt);
      for (let i = -1; i <= 1; i++) {
        alpha(i === 0 ? 1 : 0.24, () =>
          display(
            name,
            x + i * 1044,
            805,
            171,
            i === 0 ? paper : tint,
            0.97,
            "center",
            i !== 0,
          ),
        );
      }
      brandTile(
        n,
        960,
        350,
        (455 + 35 * (1 - p)) * sc,
        0.15 * Math.sin(f * 0.14),
        0.86 * hit(a, 4) - 0.33,
      );
    } else {
      const open = out(time(242, 256)),
        turn = ease(time(252, 287)),
        move = ease(time(285, 300));
      let z = (f - 242) / 30;
      const items = marks
        .map((_, i) => ({
          i,
          theta: (i * 2 * PI) / 9 + 0.37 + turn * 1.52 + 0.16 * z,
        }))
        .sort((a, b) => Math.sin(a.theta) - Math.sin(b.theta));
      for (let { i, theta } of items) {
        const front = Math.sin(theta);
        const x = 960 + Math.cos(theta) * (823 * open + 900 * move),
          y = 534 + front * (422 * open + 830 * move);
        brandTile(
          i,
          x,
          y,
          (214 + 71 * front + 103 * (1 - open)) * (1 + 0.11 * hit(270)),
          0.25 * Math.sin(theta * 2),
          0.48 * Math.cos(theta),
        );
      }
      alpha(open * (1 - move), () => {
        letter("Choose your", 960, 413, 73, paper, 510);
        display("AI MODEL.", 960, 581, 179, acid);
      });
    }
  }
  function select() {
    const scroll = ease(time(298, 325)),
      p = out(time(298, 306)),
      close = ease(time(336, 344));
    fill(paper);
    const list = [
      "DeepSeek",
      "Qwen",
      "Mistral",
      "Kimi",
      "GPT-OSS",
      "GLM",
      "Llama",
    ];
    const offset = 161 - 161 * p - 522 * scroll;
    layer(() => {
      c.translate(960, 540);
      c.rotate(-0.1 + 0.125 * p);
      c.translate(-960, -540);
      for (let [i, name] of list.entries()) {
        let y = offset + 540 + (i - 1) * 174;
        const selected = Math.abs(y - 540) < 86;
        if (selected) rect(-100, y - 83, 2180, 166, black);
        layer(() => {
          if (!selected && [3, 4, 5].includes(i)) c.filter = "brightness(0.1)";
          draw(marks[i], 813, y, 94, 94);
        });
        letter(name, 922, y + 2, 91, selected ? paper : black, 580, "left");
        if (selected) dot(1617, y, 22, acid);
      }
    });
    rect(0, 0, 604, 1080, acid);
    display("OPEN", 70, 426, 161, black, 0.85, "left");
    display("WEIGHTS.", 70, 602, 126, black, 0.85, "left");
    if (close) dot(1617, 543, 1980 * close, black);
  }
  function voice() {
    fill(black);
    const pulse =
      hit(344) +
      hit(353) +
      hit(358) +
      hit(372) +
      hit(385) +
      hit(390) +
      hit(399) +
      hit(413);
    const p = ease(time(357, 371)),
      x = 960 - 502 * p;
    light(x, 540, 785, 589, "#24413e", 0.31 + 0.25 * pulse);
    local(x, 501, 1 - 0.22 * p + 0.058 * pulse, -0.018 * hit(358), () => {
      for (let j = 0; j < 5; j++) {
        const h =
          82 +
          (1 - Math.abs(2 - j) * 0.24) *
            (193 + 154 * Math.sin(f * 0.42 + 2.6 * j) + pulse * 127);
        rect(
          (j - 2) * 128 - 49,
          -h / 2,
          98,
          h,
          grad(0, -255, 0, 280, ["#f6fff7", "#d7fe7e", "#acfb30"]),
          53,
        );
      }
    });
    alpha(1 - p, () => letter("Voice mode", 960, 889, 72, paper, 580));
    alpha(p, () => {
      draw("mic01", 869, 282, 59, 59);
      letter("Voice mode", 925, 283, 48, acid, 540, "left");
      const words = [
        ["Can I afford", 358, 448],
        ["to go", 372, 591],
        ["freelance?", 385, 728],
      ];
      for (const [w, a, y] of words)
        if (f >= a)
          letter(
            w,
            830 + 65 * hit(a, 2),
            y,
            144,
            w === "freelance?" ? acid : paper,
            585,
            "left",
          );
    });
    if (f >= 411) rect(0, 1080 - 1080 * ramp(411, 418), W, H, black);
  }
  function devices() {
    const start = out(time(418, 433)),
      move = ease(time(438, 452)),
      end = ramp(482, 492);
    fill("#08090c");
    light(915, 1090, 1360, 654, "#637080", 0.43);
    camera(
      968 - 114 * (1 - start),
      532 - 158 * (1 - start),
      1 + 0.8 * (1 - start),
      -0.028 * (1 - start),
      () => draw("sync", 960, 540, 1920, 1080),
    );
    if (f >= 445)
      alpha(1 - end, () => {
        const on = out(time(445, 448));
        display(
          "SAME CHAT.",
          950,
          123 + 61 * (1 - on),
          104,
          paper,
          0.99,
          "right",
        );
        if (f >= 459)
          display(
            "EVERY DEVICE.",
            978 + 65 * hit(459, 2),
            123,
            104,
            acid,
            0.99,
            "left",
          );
      });
    if (end) rect(0, 0, W * end, H, acid);
  }
  const cast = ["binoculars", "laptop", "letter"],
    colors = ["#64eaca", "#9492ff", "#ffae79"];
  function actor(i, x, y, s, r = 0, dark = false) {
    let id = cast[i];
    local(x, y, s, r, () => {
      if (dark) c.filter = "brightness(.08)";
      draw(id, 0, 0, 874, 874);
    });
  }
  function group() {
    const p = ease(time(533, 546)),
      exit = ease(time(561, 566));
    fill(f < 505 ? acid : black);
    if (f < 519) {
      const inv = f < 505;
      let a = f < 501 ? "MEET" : f < 505 ? "YOUR" : "SIDEKICKS.";
      const zoom = 1 + hit(inv ? (f < 501 ? 492 : 501) : 505, 2.4) * 0.22;
      display(a, 960, 546, (inv ? 454 : 301) * zoom, inv ? black : acid, 0.97);
      return;
    }
    const a = out(time(519, 528));
    const s = 1.09 - 0.13 * p;
    light(960, 1155, 1476, 680, "#35424c", 0.48);
    for (let i of [0, 2, 1]) {
      let x = 960 + (i - 1) * 579 * a,
        y = 567 + (1 - a) * 810 + 35 * Math.cos(f * 0.13 + i * 0.38);
      light(x, 878, 302, 43, "#000000", 0.96);
      actor(
        i,
        x + (i - 1) * exit * 750,
        y,
        s * (0.81 + (i === 1 ? 0.13 : 0)) * (1 + exit * 1.6),
        0.04 * Math.sin(i + f * 0.08),
      );
    }
    if (f >= 533)
      alpha(p * (1 - exit), () => {
        display("SIDEKICKS", 960, 127, 127, paper);
        letter("Three jobs. One team.", 960, 973, 53, acid, 550);
      });
  }
  function column(i, x, y, width, label, done) {
    local(x, y, 1, 0, () => {
      rect(0, 0, width, 138, "#151616");
      rect(0, 135, width, 3, "#454648");
      letter("0" + (i + 1), 31, 69, 32, "#949999", 500, "left", "Mono");
      letter(label, 121, 69, 48, paper, 510, "left");
      if (done) {
        dot(width - 73, 69, 30, acid);
        layer(() => {
          c.filter = "brightness(0)";
          draw("check", width - 73, 69, 39, 39);
        });
      }
    });
  }
  function spotlight(i, a) {
    const age = f - a,
      snap = hit(a),
      accent = colors[i],
      y = 537;
    const task = [
      ["FIND", "CLIENTS."],
      ["BUILD", "A PLAN."],
      ["DRAFT", "A PITCH."],
    ][i];
    const rhythm =
      i === 0
        ? [575, 579, 593, 607]
        : i === 1
          ? [621, 627, 639, 653]
          : [667, 673, 686, 695];
    const p = out(time(a, rhythm[0])),
      q = ease(time(rhythm[1] - 1, rhythm[1] + 4)),
      v = out(time(rhythm[2], rhythm[2] + 6));
    fill(black);
    if (!q) {
      fill(grad(0, 0, 0, H, [accent, paper]));
      display(
        ["SCOUT", "PIP", "DOT"][i],
        960,
        204,
        254 * (1 + 0.12 * snap),
        black,
        1.05,
      );
      const x = 960 + 100 * Math.sin(age * 0.12);
      light(x, 1005, 375, 49, black, 0.38);
      actor(i, x, 686 + 70 * (1 - p), 0.9 + 0.38 * (1 - p), -0.15 + 0.19 * p);
      return;
    }
    if (f < rhythm[2]) {
      fill(accent);
      layer(() => {
        c.translate(0, H * (1 - q));
        rect(0,0,W,H,black);
        local(0, 0, 1, -0.027, () => {
          display(task[0], 95, 407, 209, paper, 0.95, "left");
          display(task[1], 95, 664, 214, accent, 0.95, "left");
        });
        actor(i, 1500, 565, 1.18 + 0.15 * hit(rhythm[1] + 4), 0.065);
      });
      return;
    }
    // Perspective inserts. The copy is the result the user would actually get.
    const flash = hit(rhythm[2], 2);
    const tilted = (fn) =>
      camera(
        960 + 150 * (1 - v),
        542,
        1.02 + 0.32 * (1 - v) + 0.002 * age,
        -0.083 + 0.045 * v,
        fn,
      );
    if (i === 0) {
      fill(black);
      tilted(() => {
        let labels = [
          "Design studios",
          "Local publishers",
          "Independent brands",
        ];
        letter("Potential clients", 433, 248, 81, paper, 590, "left");
        for (let n = 0; n < 3; n++)
          column(
            n,
            410,
            336 + 142 * n,
            1090,
            labels[n],
            f >= rhythm[2] + 2 + n * 4,
          );
      });
    } else if (i === 1) {
      fill("#eff0f4");
      tilted(() => {
        const rows = [
          "Refresh portfolio",
          "Email three studios",
          "Book a first call",
        ];
        letter("First week", 455, 229, 107, black, 650, "left");
        for (let n = 0; n < 3; n++) {
          let yy = 407 + n * 147;
          rect(455, yy - 67, 1044, 2, "#b3b0bb");
          rect(462, yy - 36, 71, 71, black, 19);
          if (f >= rhythm[2] + 2 + n * 4) draw("check", 497, yy, 51, 51);
          letter(rows[n], 586, yy, 70, black, 545, "left");
        }
      });
    } else {
      fill(black);
      tilted(() => {
        rect(352, 183, 1216, 711, paper, 22);
        letter("Draft", 428, 292, 60, black, 660, "left");
        layer(() => {
          c.filter = "brightness(.1)";
          draw("mail01", 1430, 292, 68, 68);
        });
        rect(428, 370, 1041, 2, "#aaa9a1");
        letter("Hi Alex,", 428, 483, 68, black, 610, "left");
        letter(
          "I loved your new collection.",
          428,
          608,
          65,
          black,
          510,
          "left",
        );
        if (f > 699)
          letter(
            "Need a designer for the launch?",
            428,
            723,
            65,
            black,
            510,
            "left",
          );
      });
    }
    alpha(flash * 0.18, () => fill(accent));
  }
  function finale() {
    fill(black);
    let p = out(time(713, 725)),
      fold = ease(time(741, 760));
    if (f < 760) {
      fill(acid);
      camera(960, 548, 1 + 0.11 * hit(713), 0.012 * (1 - p), () => {
        display("YOUR", 111, 376, 235, black, 0.94, "left");
        display("MOVE.", 111, 689, 278, black, 0.94, "left");
        draw("cheer", 1420, 550 + 60 * (1 - p), 932, 932);
      });
      rect(0, 0, 1920, H * fold, black);
      return;
    }
    let rise = out(time(760, 773)),
      focus = out(time(782, 794));
    const y = 540 - 167 * focus;
    const size = 280 - 92 * focus + 110 * (1 - rise);
    logo(960, y, size * (1 + 0.022 * hit(787)));
    alpha(focus, () => {
      draw("wordmark", 960, 590, 641);
      letter("Private. Secure. Always.", 960, 731, 54, paper, 535);
      if (f >= 805)
        letter("chuk.chat", 960, 917, 36, acid, 520, "center", "Mono");
    });
  }
  const sequences = (n) => {
    if (n >= 119 && n < 196) {
      const lock =
        n < 145
          ? Math.floor((48 * (n - 119)) / 26)
          : Math.min(95, 48 + n - 145);
      return { lock };
    }
    if (n >= 418 && n < 492) {
      const k =
        n < 438
          ? mix(5, 22, (n - 418) / 20)
          : n < 459
            ? mix(22, 87, ease((n - 438) / 21))
            : mix(87, 164, (n - 459) / 32);
      return { sync: Math.round(k) };
    }
    if (n >= 519 && n < 565)
      return {
        binoculars: (n - 519) % 90,
        laptop: (n - 503) % 90,
        letter: (n - 487) % 90,
      };
    if (n >= 565 && n < 713)
      return { [cast[n < 612 ? 0 : n < 658 ? 1 : 2]]: (n - 565) % 90 };
    if (n >= 713 && n < 760) return { cheer: n - 713 };
    return {};
  };
  // A short directional shutter at the cut into and out of each close-up.
  const temp = document.createElement("canvas");
  temp.width = W;
  temp.height = H;
  const tc = temp.getContext("2d", { alpha: false });
  function shutter() {
    let whip = [
      79, 116, 194, 241, 296, 342, 417, 490, 518, 563, 609, 656, 711, 758,
    ].find((v) => f === v || f === v - 1);
    if (whip == null) return;
    tc.drawImage(c.canvas, 0, 0);
    const amp = f === whip ? 1 : 0.43;
    layer(() => {
      for (let j = 1; j <= 9; j++) {
        const k = (j / 9) * amp;
        c.globalAlpha = 0.12 * (1 - j / 12);
        c.drawImage(temp, -55 * k, -33 * k, W + 125 * k, H + 66 * k);
      }
    });
  }
  function scene(n) {
    f = n;
    layer(() => {
      if (f < 46) hook();
      else if (f < 80) dare();
      else if (f < 119) chat();
      else if (f < 196) lock();
      else if (f < 298) models();
      else if (f < 344) select();
      else if (f < 418) voice();
      else if (f < 492) devices();
      else if (f < 565) group();
      else if (f < 612) spotlight(0, 565);
      else if (f < 658) spotlight(1, 612);
      else if (f < 713) spotlight(2, 658);
      else finale();
    });
    shutter();
    texture(0.083);
  }
  const load = async (path) => {
    const a = new Image();
    a.src = "media/" + path;
    await a.decode();
    return a;
  };
  let req = 0;
  window.paintFrame = async (n) => {
    const request = ++req;
    const arr = await Promise.all(
      Object.entries(sequences(n)).map(async ([id, k]) => [
        id,
        await load(id + "/" + String(k).padStart(3, "0") + ".png"),
      ]),
    );
    if (request === req) {
      Object.assign(still, Object.fromEntries(arr));
      scene(n);
    }
  };
  window.ready = Promise.all([
    document.fonts.load("400 300px Anton"),
    document.fonts.load("520 40px Mono"),
    document.fonts.load("550 80px Inter"),
    ...[...marks, "mic01", "mail01", "check", "logo", "wordmark", "grain"].map(
      async (id) => {
        img[id] = await load(
          id + (["logo", "grain", "wordmark"].includes(id) ? ".png" : ".svg"),
        );
      },
    ),
  ]).then(() => {
    let pos = { n: 0 };
    window.__timelines = {
      mist: gsap
        .timeline({ paused: true })
        .to(pos, {
          n: 842,
          duration: 842 / 30,
          ease: "none",
          onUpdate: () => window.paintFrame(Math.floor(pos.n)),
        }),
    };
    scene(0);
  });
})();
