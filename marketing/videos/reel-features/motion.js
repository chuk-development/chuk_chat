(() => {
  const c = document.querySelector("canvas").getContext("2d", { alpha: false }),
    img = {},
    seq = {};
  const W = 1920,
    H = 1080,
    pi = Math.PI,
    white = "#f6f7fc",
    ice = "#c9d5ff",
    lilac = "#b6baff",
    mint = "#99f5e1",
    coal = "#090a0d";
  const clamp = (x) => Math.max(0, Math.min(x, 1)),
    out = (x) => 1 - (1 - clamp(x)) ** 4,
    curve = (x) => clamp(x) ** 2 * (3 - 2 * clamp(x)),
    ease = (x) =>
      clamp(x) < 0.5 ? 16 * clamp(x) ** 5 : 1 - (-2 * clamp(x) + 2) ** 5 / 2;
  const mix = (a, b, t) => a + (b - a) * t,
    rand = (i) => {
      const x = Math.sin(187.839 * i + 16) * 5831;
      return x - Math.floor(x);
    };
  const layer = (fn) => {
    c.save();
    fn();
    c.restore();
  };
  const alpha = (a, fn) => {
    if (a > 0)
      layer(() => {
        c.globalAlpha *= clamp(a);
        fn();
      });
  };
  function around(x, y, s, fn, r = 0) {
    layer(() => {
      c.translate(x, y);
      c.rotate(r);
      c.scale(s, s);
      fn();
    });
  }
  function linear(x, y, u, v, stops) {
    const g = c.createLinearGradient(x, y, u, v);
    stops.forEach((s, i) => g.addColorStop(i / (stops.length - 1), s));
    return g;
  }
  function box(x, y, w, h, r, fill, border, lw = 1) {
    c.beginPath();
    c.roundRect(x, y, w, h, r);
    c.fillStyle = fill;
    c.fill();
    if (border) {
      c.strokeStyle = border;
      c.lineWidth = lw;
      c.stroke();
    }
  }
  function image(a, x, y, w, h) {
    const s = typeof a === "string" ? img[a] : a;
    if (!s) return;
    h = h ?? (w * s.naturalHeight) / s.naturalWidth;
    c.drawImage(s, x - w / 2, y - h / 2, w, h);
  }
  function dot(x, y, r, fill) {
    c.fillStyle = fill;
    c.beginPath();
    c.arc(x, y, r, 0, 2 * pi);
    c.fill();
  }
  function light(x, y, w, h, col, a, angle = 0) {
    alpha(a, () => {
      c.translate(x, y);
      c.rotate(angle);
      c.scale(w, h);
      let g = c.createRadialGradient(0, 0, 0, 0, 0, 1);
      g.addColorStop(0, col);
      g.addColorStop(1, col + "00");
      c.fillStyle = g;
      c.fillRect(-1, -1, 2, 2);
    });
  }
  function pen(size, w = 570, face = "Inter") {
    c.font = w + " " + size + "px " + face;
    c.letterSpacing = (face === "Display" ? -0.035 : -0.055) * size + "px";
    c.textBaseline = "middle";
  }
  function type(
    str,
    x,
    y,
    size,
    color = white,
    w = 570,
    align = "center",
    face = "Inter",
  ) {
    pen(size, w, face);
    c.textAlign = align;
    c.fillStyle = color;
    c.fillText(str, x, y);
    return c.measureText(str).width;
  }
  function reveal(
    s,
    x,
    y,
    size,
    d,
    color = white,
    w = 570,
    align = "center",
    face = "Inter",
  ) {
    const p = out(d / 0.49);
    if (!p) return;
    layer(() => {
      c.beginPath();
      c.rect(-2400, y - size * 0.72, 5200, size * 1.48);
      c.clip();
      type(s, x, y + size * 1.32 * (1 - p), size, color, w, align, face);
    });
  }
  function metallic(y, h) {
    return linear(0, y - h * 0.51, 0, y + h * 0.51, [
      "#ffffff",
      "#fff",
      "#dde1ee",
      "#97a0ba",
    ]);
  }
  function floor(t, strength = 1) {
    c.fillStyle = "#06070a";
    c.fillRect(0, 0, W, H);
    light(
      860 + 170 * Math.sin(t * 0.58),
      1230,
      1400,
      920,
      "#293657",
      0.66 * strength,
    );
    light(
      1110 + 220 * Math.cos(0.77 * t),
      1150,
      860,
      340,
      "#6874ae",
      0.6 * strength,
    );
    light(1740, 220, 900, 630, "#454267", 0.18 * strength);
    light(128, 0, 800, 540, "#2d4d70", 0.22 * strength);
  }
  // A field of fine, continuous fibres curls toward the focal point.
  function silk(t, strength = 1) {
    alpha(strength, () => {
      c.globalCompositeOperation = "screen";
      for (let i = 0; i < 88; i++) {
        let k = i / 87,
          phase = t * 0.69 + k * 1.8,
          a = 146 * Math.sin(phase),
          y = 780 + k * 310 + a;
        c.beginPath();
        c.moveTo(-60, y);
        c.bezierCurveTo(
          530,
          y + 260 * Math.cos(phase),
          1030,
          640 - 365 * Math.cos(k + t * 0.63),
          2010,
          790 - 510 * Math.cos(phase + 0.24),
        );
        c.lineWidth = 0.85 + 1.5 * k;
        c.strokeStyle = "rgba(153,177,255," + (0.033 + 0.093 * k ** 3) + ")";
        c.stroke();
      }
    });
  }
  function grain(f) {
    alpha(0.036, () => {
      c.globalCompositeOperation = "soft-light";
      c.translate(-((f * 41) % 640), -((f * 67) % 640));
      c.fillStyle = c.createPattern(img.grain, "repeat");
      c.fillRect(0, 0, W + 640, H + 640);
    });
  }
  function pop(d) {
    return d <= 0 ? 0 : 1 - Math.exp(-9 * d) * Math.cos(11 * d);
  }
  function bubble(s, x, y, size, bright = false) {
    pen(size, 500);
    let w = c.measureText(s).width + 1.75 * size,
      h = 2.12 * size;
    box(
      x - w / 2,
      y - h / 2,
      w,
      h,
      [size, size, 0.28 * size, size],
      bright
        ? linear(x, y - h * 0.5, x + 100, y + h * 0.5, ["#e2e8ff", "#b6c6ff"])
        : "#181a21",
      bright ? "#f5f7ff" : "#333844",
      1.8,
    );
    type(s, x, y, size, bright ? "#111421" : white, 500);
  }
  function hook(t) {
    floor(t);
    const q = ease((t - 1.22) / 0.46),
      exit = curve((t - 2.57) / 0.51);
    let words = [
      "Can I afford to go freelance?",
      "How do I tell my partner?",
      "Am I ready to quit?",
      "What if this goes wrong?",
      "Can we still afford rent?",
      "How do I ask for a raise?",
      "Help me write a resignation.",
      "Why do I feel so stuck?",
    ];
    for (let i = 0; i < 8; i++) {
      const a = (i / 8) * 2 * pi - 0.35 + t * 0.095,
        dx = 945 * Math.cos(a),
        dy = 523 * Math.sin(a);
      alpha((0.39 + 0.1 * Math.cos(i)) * (1 - exit), () =>
        around(
          960 + dx * (1 - exit),
          540 + dy * (1 - exit),
          (0.83 + 0.12 * Math.sin(a)) * (1 - exit),
          () => bubble(words[i], 0, 0, 44),
          Math.sin(a) * 0.16,
        ),
      );
    }
    around(960, 530, 1.05 - 0.065 * out(t / 0.68), () => {
      alpha(1 - q, () => {
        type("Nothing to hide?", 0, 4 - 170 * q, 163, metallic(0, 170), 620);
      });
      alpha(q * clamp(1 - 2.1 * exit), () => {
        type(
          "Post your AI chats.",
          0,
          160 * (1 - q) - 450 * exit,
          151,
          white,
          620,
        );
      });
    });
    if (t < 1.38) {
      let w = 390 * out((t - 0.35) / 0.48);
      alpha((1 - q) * clamp(w / 60), () => {
        c.lineWidth = 10;
        c.strokeStyle = lilac;
        c.lineCap = "round";
        c.beginPath();
        c.moveTo(1160, 637);
        c.quadraticCurveTo(1160 + w * 0.42, 610, 1160 + w, 624);
        c.stroke();
      });
    }
    alpha((exit - 0.31) * 1.6, () =>
      around(960, 540 + 90 * (1 - exit), 0.53 + 0.47 * exit, () =>
        bubble(words[0], 0, 0, 64, true),
      ),
    );
  }
  function secure(d, f) {
    floor(d, 1.15);
    let collapse = ease((d - 0.04) / 0.77),
      x = 960 + 428 * ease((d - 0.29) / 1.01);
    alpha(1 - collapse, () =>
      around(960, 540, 1 - 0.93 * collapse, () =>
        bubble("Can I afford to go freelance?", 0, 0, 64, true),
      ),
    );
    for (let i = 0; i < 210; i++) {
      const p = clamp((d - 0.12 - rand(i) * 0.45) / 1.04),
        a = 2 * pi * rand(i + 320),
        r = rand(i + 972);
      if (p > 0 && p < 1)
        alpha(Math.sin(p * pi), () => {
          let px = mix(960 + 650 * Math.cos(a) * r, x, p),
            py =
              530 + Math.sin(a) * (70 + 235 * Math.sin(p * pi)) * r * (1 - p);
          dot(px, py, 1 + 3 * r, i % 2 ? white : ice);
        });
    }
    let enter = out((d - 0.28) / 0.66),
      z = ease((d - 2.94) / 0.41);
    light(x, 864, 378, 54, "#020205", 0.92);
    light(x, 490, 615, 505, "#6779c5", 0.29 * enter);
    alpha(enter, () =>
      around(x, 523, enter * (1.02 + 0.023 * d + z * 2.7), () =>
        image(seq.lock, 0, 0, 818, 818),
      ),
    );
    alpha(1 - z, () => {
      reveal(
        "Encrypted",
        148,
        423,
        136,
        d - 0.65,
        metallic(423, 136),
        610,
        "left",
      );
      reveal("on your device.", 148, 565, 122, d - 0.81, white, 545, "left");
      reveal("Before cloud storage.", 154, 713, 57, d - 1.27, ice, 480, "left");
    });
    light(x, 466, 870, 26, "#d7f0ff", 0.7 * Math.exp(-Math.abs(d - 1.6) * 11));
    light(x, 476, 840, 840, "#c7ceff", 0.18 * Math.exp(-Math.abs(d - 1.6) * 8));
  }
  const providers = [
    ["deepseek", "DeepSeek"],
    ["qwen", "Qwen"],
    ["mistral", "Mistral"],
    ["zai", "GLM"],
    ["moonshot", "Kimi"],
    ["meta", "Llama"],
    ["openai", "gpt-oss"],
    ["google", "Gemma"],
    ["minimax", "MiniMax"],
  ];
  function tile(id, x, y, side, angle, skew, opacity) {
    alpha(opacity, () =>
      around(
        x,
        y,
        side / 200,
        () => {
          c.transform(Math.cos(skew), Math.sin(skew) * 0.14, 0, 1, 0, 0);
          const edge = linear(-115, -112, 96, 116, [
            "#272b38",
            "#a2aab9",
            "#292c37",
            "#10131c",
            "#999ead",
            "#181a23",
          ]);
          c.shadowBlur = 41;
          c.shadowOffsetY = 26;
          c.shadowColor = "#010105c9";
          box(-100, -94, 200, 207, 54, edge);
          c.shadowBlur = 0;
          c.shadowOffsetY = 0;
          box(
            -99,
            -100,
            198,
            200,
            52,
            linear(-77, -100, 70, 105, ["#383b49", "#181a23", "#101217"]),
            linear(-80, -105, 80, 95, [
              "#e4e6f4",
              "#525768",
              "#292a31",
              "#737987",
            ]),
            2.8,
          );
          image(id, 0, 0, 110, 110);
          light(-48, -81, 59, 3, "#f3fdff", 0.36, -0.21);
        },
        angle,
      ),
    );
  }
  function models(d) {
    floor(d, 1.05);
    silk(d, 0.42);
    const spread = out(d / 0.82),
      shift = ease((d - 2.05) / 0.75),
      close = ease((d - 4.42) / 0.51);
    const angle = -(1 - spread) * 1.25 - d * 0.39 + shift * 1.72;
    const items = providers
      .map(([id, name], i) => ({
        id,
        name,
        i,
        a: (i * pi * 2) / providers.length + angle,
      }))
      .sort((a, b) => Math.sin(a.a) - Math.sin(b.a));
    for (const { a, i, id } of items) {
      let z = Math.sin(a),
        s = 0.85 + 0.22 * z,
        pos = ((i + 1) % 9) - 1;
      let x = mix(
        960 + 799 * Math.cos(a) * spread,
        960 + (pos - 3 * ease((d - 2.55) / 1.45)) * 410,
        shift,
      );
      let y = mix(
        523 + 407 * z * spread,
        478 + (1 - Math.max(0, 1 - Math.abs(x - 960) / 410)) * 82,
        shift,
      );
      let focus = Math.max(0, 1 - Math.abs(x - 960) / 410);
      let size = mix(206 * s, 260 + 131 * focus, shift);
      tile(
        id,
        x,
        y,
        size * (1 + close * 2.9),
        Math.sin(a * 2) * 0.17 * (1 - shift),
        mix(
          0.47 * Math.cos(a),
          clamp(Math.abs(x - 960) / 700) * Math.sign(x - 960) * 0.62,
          shift,
        ),
        (0.82 + 0.18 * z) * (1 - close),
      );
    }
    alpha(1 - shift, () => {
      reveal("Choose your", 960, 449, 102, d - 0.12, metallic(449, 112));
      reveal("AI model.", 960, 568, 123, d - 0.25, ice, 630);
    });
    alpha(shift * (1 - close), () => {
      type("Open-weight models", 960, 164, 68, white, 565);
      const a = 3 * ease((d - 2.55) / 1.45);
      for (let i = 0; i <= 3; i++)
        alpha(1 - Math.abs(a - i) * 1.32, () =>
          type(providers[i][1], 960 + (i - a) * 400, 821, 91, white, 605),
        );
    });
  }
  function voice(d) {
    floor(d, 1.28);
    const enter = out(d / 0.56),
      pull = ease((d - 0.82) / 0.86),
      exit = ease((d - 4.05) / 0.47);
    const x = 960 - 502 * pull,
      y = 505,
      scale = (0.74 + 0.26 * enter) * (1 - 0.19 * pull);
    light(x, y, 585, 596, "#196888", 0.33);
    light(x, y, 425, 379, "#546eff", 0.23);
    for (let i = 0; i < 4; i++) {
      let p = (d * 0.56 + i * 0.25) % 1;
      alpha(0.38 * (1 - p), () => {
        c.beginPath();
        c.arc(x, y, scale * (224 + p * 372), 0, pi * 2);
        c.strokeStyle = "#b9daef";
        c.lineWidth = 1.6;
        c.stroke();
      });
    }
    around(x, y, scale, () => {
      for (let i = -2; i < 3; i++) {
        let h =
          76 +
          enter *
            (1 - Math.abs(i) / 3) *
            355 *
            (0.54 +
              0.32 * Math.sin(d * 10 + i * 2.7) +
              0.13 * Math.sin(d * 17 + i * 0.7));
        let g = linear(-80, -130, 92, 145, ["#efffff", "#9df6ef", "#a5baff"]);
        box(i * 84 - 34, -h / 2, 68, h, 34, g);
      }
    });
    if (pull < 1)
      alpha(1 - pull, () => type("Voice mode", 960, 832, 68, white, 540));
    alpha(pull, () => {
      type("Voice mode", 880, 264, 52, mint, 520, "left");
      reveal("Can I afford", 872, 405, 119, d - 1.05, white, 590, "left");
      reveal("to go freelance?", 872, 542, 115, d - 1.47, white, 590, "left");
      if (!window.callPreview) {
        const done = out((d - 3.78) / 0.38);
        box(880, 700, 390, 116, 58, "#202a34", "#435361", 2);
        image("mic01", 946, 758, 46, 46);
        alpha(1 - done, () => {
          dot(1029, 758, 10, "#ff8282");
          type("0:0" + Math.floor(d), 1139, 758, 45, white, 510);
        });
        alpha(done, () => {
          image("check", 1030, 758, 39, 39);
          type("Ready", 1144, 758, 42, mint, 520);
        });
        return;
      }
      for (let [i, id] of ["mic01", "volume-high", "call-end01"].entries()) {
        const xx = 942 + i * 134;
        box(
          xx - 53,
          706,
          106,
          106,
          40,
          i === 2 ? "#ee746d" : "#292e39",
          "#454957",
        );
        image(id, xx, 759, 44, 44);
      }
    });
    if (exit > 0) light(960, 540, 2200, 1400, "#a8c8ff", exit * 0.38);
  }
  function sync(d) {
    floor(d, 1.3);
    light(860, 1040, 940, 83, "#51597b", 0.5);
    image(seq.sync, 960, 540, 1920, 1080);
    reveal(
      "One chat. All your devices.",
      960,
      131,
      88,
      d - 1.11,
      metallic(131, 91),
      585,
    );
    // A reflection crosses both screens as the same conversation arrives.
    if (d > 1.8 && d < 2.77) {
      let s = (d - 1.8) / 0.97;
      light(
        444 + 1080 * ease(s),
        538,
        220,
        4,
        "#a5e6ff",
        0.6 * Math.sin(pi * s),
      );
      light(
        444 + 1080 * ease(s),
        538,
        28,
        21,
        "#c7e9ff",
        0.79 * Math.sin(pi * s),
      );
    }
  }
  const roles = [
    ["binoculars", "Scout", "Find clients", "Design studios", mint, "globe02"],
    ["laptop", "Pip", "Build a plan", "First month", lilac, "attachment01"],
    ["letter", "Dot", "Draft a pitch", "Introduction", "#ffc49e", "mail01"],
  ];
  function talent(d) {
    floor(d, 1.1);
    silk(d, 0.38);
    const intro = out(d / 0.59),
      line = ease((d - 1.65) / 0.59);
    reveal("Meet your Sidekicks.", 960, 204, 115, d, metallic(204, 120), 610);
    for (let [i, [id, name, task, _, col]] of roles.entries()) {
      let enter = pop(d - i * 0.14 + 0.06);
      if (!enter) continue;
      const x = 960 + (i - 1) * (565 + 30 * (1 - intro)),
        y = 557 + (1 - enter) * 430 + 8 * Math.sin(3.2 * d + i);
      light(x, 792, 269, 41, "#000000", 0.96);
      light(x, 570, 384, 420, col, 0.17 * enter);
      around(x, y, enter * (1 + 0.04 * Math.cos(3 * d + i)), () =>
        image(seq[id], 0, 0, 516, 516),
      );
      reveal(name, x, 874 - 26 * line, 61, d - 0.6 - 0.1 * i, col, 560);
      alpha(line, () => type(task, x, 928 + 16 * (1 - line), 43, white, 510));
    }
  }
  function inkPaper(x, y, w, h, ang, col) {
    around(
      x,
      y,
      1,
      () => {
        c.shadowColor = "#01031199";
        c.shadowBlur = 41;
        c.shadowOffsetY = 27;
        box(-w / 2, -h / 2, w, h, 18, col);
        c.shadowBlur = 0;
        c.shadowOffsetY = 0;
      },
      ang,
    );
  }
  function miniLetter(d, x, y, sc) {
    around(
      x,
      y,
      sc,
      () => {
        let enter = out(d / 0.59);
        inkPaper(6, -16, 552, 302, 0.069, "#9b95b6");
        inkPaper(-6, -22, 562, 309, -0.058, "#ced4e6");
        inkPaper(0, -37 - 71 * enter, 563, 295, -0.006, "#f9f8f2");
        type(
          "A quick introduction",
          -239,
          -177 - 30 * enter,
          36,
          "#252534",
          660,
          "left",
        );
        type("Hi there,", -239, -110 - 32 * enter, 29, "#494957", 510, "left");
        for (let i = 0; i < 3; i++) {
          let p = out((d - 0.4 - 0.09 * i) / 0.49);
          if (p)
            box(
              -239,
              -75 - 30 * enter + 31 * i,
              [470, 422, 287][i] * p,
              10,
              5,
              "#c7c6ce",
            );
        }
        c.fillStyle = linear(-200, -12, 214, 220, [
          "#f6ac80",
          "#ffe2c4",
          "#efad8a",
        ]);
        c.beginPath();
        c.moveTo(-304, -141);
        c.lineTo(0, 53);
        c.lineTo(304, -141);
        c.lineTo(304, 213);
        c.lineTo(-304, 213);
        c.closePath();
        c.fill();
        c.fillStyle = linear(0, -22, 0, 212, ["#ffdec6", "#ffb68f"]);
        c.beginPath();
        c.moveTo(-304, 213);
        c.lineTo(-23, -2);
        c.quadraticCurveTo(0, -18, 23, -2);
        c.lineTo(304, 213);
        c.closePath();
        c.fill();
        image("logo", 0, 109, 66);
      },
      -0.046 + 0.03 * Math.sin(d * 1.3),
    );
  }
  function plan(d) {
    inkPaper(0, 0, 555, 463, 0.065, "#888ab7");
    inkPaper(0, 0, 560, 474, -0.037, "#b4bbed");
    inkPaper(0, 0, 568, 474, 0, "#f3f4fc");
    type("My first month", -227, -153, 48, "#17192a", 655, "left");
    for (let [i, s] of [
      "Update portfolio",
      "Reach out to studios",
      "Book a first call",
    ].entries()) {
      const y = -42 + i * 83;
      box(-227, y - 19, 38, 38, 11, "#d4d7f0", "#c2c7ee");
      let p = pop(d - 0.22 - i * 0.23);
      if (p)
        around(-208, y, p, () => {
          box(-20, -20, 40, 40, 12, "#6666cc");
          image("check", 0, 0, 29, 29);
        });
      type(s, -161, y, 34, "#252839", 500, "left");
    }
  }
  function clients(d) {
    let a = out(d / 0.68);
    for (let i = 2; i >= 0; i--) {
      const rot = (i - 1) * 0.117 * a;
      around(
        0,
        0,
        1,
        () => {
          let y = (i - 1) * 108 * a;
          inkPaper(0, y, 505, 225, 0, ["#f4fcf6", "#b6efdd", "#70c1b6"][i]);
          const color = "#123733";
          if (i === 0) {
            type("Design studios", -206, y - 51, 42, color, 660, "left");
            type("Potential clients", -206, y + 12, 31, "#32655f", 480, "left");
          }
        },
        rot,
      );
    }
    around(197, 102, 0.6 + 0.45 * a, () => {
      c.rotate(0.15 * Math.cos(d * 3));
      c.lineCap = "round";
      c.lineWidth = 44;
      c.strokeStyle = "#9bbebd";
      c.beginPath();
      c.moveTo(64, 68);
      c.lineTo(164, 171);
      c.stroke();
      dot(0, 0, 131, "#1b303a");
      dot(
        0,
        0,
        126,
        linear(-110, -80, 100, 95, ["#fff", "#5c8e8f", "#fbffff"]),
      );
      dot(0, 0, 110, "#142d37");
      dot(0, 0, 105, linear(0, -105, 0, 115, ["#97efe4", "#5bafba"]));
      image("globe02", 0, 0, 139, 139);
      light(-43, -69, 59, 12, "#ffffff", 0.54, -0.48);
    });
  }
  function working(d) {
    const index = d < 2.1 ? 0 : d < 4.2 ? 1 : 2;
    const age = d - index * 2.1,
      [id, name, task, _, col] = roles[index],
      entry = out(age / 0.45),
      leave = ease((age - 1.85) / 0.31);
    floor(d);
    light(530, 579, 765, 675, col, 0.23);
    const x = 487 - 508 * (1 - entry) - 730 * leave + 24 * Math.sin(age * 2.7);
    light(x, 849, 337, 42, "#04050b", 0.9);
    image(seq[id], x, 548 + 19 * Math.sin(age * 3), 682, 682);
    const rx = 1330 + 704 * (1 - entry) - 300 * leave;
    around(rx, 492, entry * (1 + 0.03 * Math.cos(age * 3)), () => {
      if (index === 0) clients(age);
      else if (index === 1) plan(age);
      else miniLetter(age, 0, 14, 1);
    });
    reveal(task, 1322, 876, 80, age - 0.02, white, 600);
  }
  function ready(d) {
    floor(d, 1.13);
    let p = out(d / 0.39),
      q = ease((d - 2.25) / 0.55);
    alpha(1 - q, () => {
      light(1322, 532, 621, 588, "#9e94ff", 0.34);
      image(seq.cheer, 1379, 517 + 8 * Math.sin(5 * d), 752 * p, 752 * p);
      reveal("Three tasks.", 176, 410, 129, d, metallic(410, 129), 610, "left");
      reveal("One team.", 176, 555, 129, d - 0.19, ice, 610, "left");
      let z = out((d - 0.66) / 0.44);
      alpha(z, () => {
        dot(209, 735, 31, mint);
        layer(() => {
          c.filter = "brightness(.12)";
          image("check", 209, 735, 44, 44);
        });
        type("Ready for your review", 270, 735, 57, white, 485, "left");
      });
    });
  }
  function finish(d) {
    floor(d, 0.84);
    silk(d + 0.5, 0.82);
    const p = ease((d - 1.55) / 0.69);
    alpha(1 - p, () =>
      around(960, 526, 1 + 0.065 * d, () => {
        reveal("Your next move", 0, -78, 119, d, white, 580);
        reveal(
          "is yours.",
          0,
          90,
          178,
          d - 0.17,
          ice,
          600,
          "center",
          "Display",
        );
      }),
    );
    alpha(p, () =>
      around(960, 520, 1.18 - 0.18 * p + 0.017 * Math.sin(d), () => {
        image("logo", 0, -202, 203);
        image("wordmark", 0, 27, 663);
        type("Private. Secure. Always.", 0, 165, 52, "#d1d6e8", 480);
        alpha(out((d - 2.8) / 0.57), () =>
          type("chuk.chat", 0, 351, 36, ice, 515),
        );
      }),
    );
  }
  const frameName = (id, n) =>
    "media/" + id + "/" + String(n).padStart(3, "0") + ".png";
  const load = async (path) => {
    const a = new Image();
    a.src = path;
    await a.decode();
    return a;
  };
  const pictures = [
    "logo",
    "wordmark",
    "grain",
    ...providers.map((p) => p[0]),
    "mic01",
    "volume-high",
    "call-end01",
    "globe02",
    "check",
  ];
  function sources(f) {
    if (f >= 94 && f < 195) return { lock: Math.min(95, f - 94) };
    if (f >= 475 && f < 640) return { sync: f - 475 };
    if (f >= 640 && f < 752)
      return Object.fromEntries(roles.map(([id]) => [id, (f - 640) % 90]));
    if (f >= 752 && f < 941)
      return { [roles[Math.floor((f - 752) / 63)][0]]: (f - 752) % 63 };
    if (f >= 941 && f < 1025) return { cheer: Math.min(f - 941, 50) };
    return {};
  }
  function draw(f) {
    const t = f / 30;
    layer(() => {
      if (f < 94) hook(t);
      else if (f < 195) secure((f - 94) / 30, f);
      else if (f < 339) models((f - 195) / 30);
      else if (f < 475) voice((f - 339) / 30);
      else if (f < 640) sync((f - 475) / 30);
      else if (f < 752) talent((f - 640) / 30);
      else if (f < 941) working((f - 752) / 30);
      else if (f < 1025) ready((f - 941) / 30);
      else finish((f - 1025) / 30);
    });
    for (let b of [
      44, 94, 142, 195, 339, 475, 640, 752, 815, 878, 941, 1025, 1084,
    ]) {
      let a = Math.exp(-Math.abs(f - b) * 0.69);
      if (a > 0.015)
        alpha(a * 0.16, () => {
          c.fillStyle = "#d0d5ff";
          c.fillRect(0, 0, W, H);
        });
    }
    grain(f);
  }
  let request = 0;
  window.paintFrame = async (f) => {
    const key = ++request;
    const images = await Promise.all(
      Object.entries(sources(f)).map(async ([id, n]) => [
        id,
        await load(frameName(id, n)),
      ]),
    );
    if (key === request) {
      Object.assign(seq, Object.fromEntries(images));
      draw(f);
    }
  };
  window.ready = Promise.all([
    document.fonts.load("600 64px Inter"),
    document.fonts.load("600 64px Display"),
    ...pictures.map(async (id) => {
      img[id] = await load(
        "media/" +
          id +
          (["logo", "wordmark", "grain"].includes(id) ? ".png" : ".svg"),
      );
    }),
  ]).then(() => {
    let playhead = { n: 0 };
    window.__timelines = {
      features: gsap.timeline({ paused: true }).to(playhead, {
        n: 1210.5,
        duration: 40.35,
        ease: "none",
        onUpdate: () => window.paintFrame(Math.floor(playhead.n)),
      }),
    };
    draw(0);
  });
})();
