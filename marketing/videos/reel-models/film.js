(() => {
  const c = document.querySelector("canvas").getContext("2d", { alpha: false }),
    imgs = {};
  const accent = "#afb3b6",
    white = "#e4e6e7",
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
  function brand(x, y, w, markOnly = false) {
    c.save();
    c.filter = "invert(1)";
    let s = markOnly ? w : w * 0.202;
    c.drawImage(imgs.mark, x, y - s / 2, s, s);
    if (!markOnly)
      c.drawImage(imgs.word, x + s * 1.04, y - w * 0.071, w * 0.79, w * 0.142);
    c.restore();
  }
  const bg = "#141415",
    providers = ["zai", "deepseek", "moonshot", "minimax", "qwen", "openai"];
  const question = "How do I tell my team I’m leaving?";
  const abs = Math.abs,
    pi = Math.PI;
  function camera(x, y, s, angle = 0) {
    c.translate(720, 405);
    c.rotate(angle);
    c.scale(s, s);
    c.translate(-x, -y);
  }
  function layer(fn) {
    c.save();
    fn();
    c.restore();
  }
  function plate(x, y, w, h, r, fill, stroke) {
    c.beginPath();
    c.roundRect(x, y, w, h, r);
    c.fillStyle = fill;
    c.fill();
    if (stroke) {
      c.strokeStyle = stroke;
      c.lineWidth = 1.5;
      c.stroke();
    }
  }
  function icon(name, x, y, w) {
    c.drawImage(imgs[name], x - w / 2, y - w / 2, w, w);
  }
  function chip(s, x, y, size, bright = false) {
    c.font = "490 " + size + "px Inter";
    c.letterSpacing = -size * 0.045 + "px";
    let w = c.measureText(s).width + size * 1.65;
    plate(
      x - w / 2,
      y - size * 0.99,
      w,
      size * 1.98,
      [size * 0.88, size * 0.88, size * 0.23, size * 0.88],
      bright ? white : "#222425",
      bright ? null : "#37393b",
    );
    text(s, x, y, size, bright ? bg : white, 490, "center");
  }
  function typing(str, x, y, t, duration, size) {
    let part = str.slice(0, Math.floor(clamp(t / duration) * str.length));
    text(part, x, y, size, white, 480);
    if (t < duration + 0.12 || Math.cos(t * 10) > 0) {
      c.fillStyle = accent;
      c.fillRect(
        x + c.measureText(part).width + 2,
        y - size * 0.59,
        1.8,
        size * 1.18,
      );
    }
  }
  function click(x, y, t) {
    let p = out(t / 0.5);
    if (t >= 0 && p < 1) {
      c.strokeStyle = "rgba(228,230,231," + (1 - p) + ")";
      c.lineWidth = 1.25;
      c.beginPath();
      c.arc(x, y, 10 + 50 * p, 0, 2 * pi);
      c.stroke();
    }
    c.fillStyle = "#fff";
    c.strokeStyle = "#111";
    c.lineWidth = 1.2;
    let path = new Path2D("M0 0 L6 22 L10 15 L16 24 L20 21 L14 13 L22 12 Z");
    layer(() => {
      c.translate(x, y);
      c.scale(0.79, 0.79);
      c.fill(path);
      c.stroke(path);
    });
  }
  function intro(t) {
    const p = out(t / 1.53),
      q = ease((t - 1.42) / 1.69);
    camera(
      715 - 128 * p + 160 * q,
      361 - 38 * p + 47 * q,
      1.94 + 1.68 * p - 1.54 * q,
      -0.028 * Math.sin(t * 2),
    );
    c.drawImage(imgs.home, 0, 0, 1440, 810);
    brand(617 - 96 * p + 96 * q, 265, 206);
    typing(question, 432, 348, t + 0.21, 2.4, 16);
    if (t > 2.31)
      click(
        1075 - 174 * out((t - 2.31) / 0.68),
        522 - 107 * out((t - 2.31) / 0.68),
        t - 2.99,
      );
  }
  function picker(t) {
    let enter = out(t / 0.31),
      p = ease(t / 1.97),
      q = ease((t - 1.8) / 0.43);
    camera(
      905 + 30 * p,
      406 - 59 * enter + 38 * p,
      2.16 + 0.63 * enter + 1.5 * q,
      -0.025 + 0.025 * p,
    );
    c.drawImage(imgs.home, 0, 0, 1440, 810);
    typing(question, 432, 348, 3, 2, 16);
    let i = t < 0.56 ? 1 : t < 0.92 ? 3 : t < 1.24 ? 5 : 2;
    c.globalAlpha = enter;
    c.shadowBlur = 42;
    c.shadowColor = "#0009";
    c.drawImage(imgs[i], 755, 169 + 32 * (1 - enter), 328, 418);
    c.shadowBlur = 0;
    click(
      915 + 42 * Math.sin(t * 3),
      342 + 75 * Math.sin(t * 4.4) * Math.sin(t * 1.9),
      t - 1.69,
    );
  }
  // The actual interlocking CC silhouette is repeated along the optical axis.
  function tunnel(t, d, reverse = false) {
    let p = clamp(t / d);
    if (reverse) p = 1 - p;
    c.translate(720, 405);
    c.rotate((1 - p) * -0.8);
    for (let i = 18; i >= 0; i--) {
      let f = i / 18,
        w = 210 * Math.exp((1 - p) * 2.65 + f * 2.35);
      c.save();
      c.rotate(f * (0.65 + 0.65 * Math.sin(3 * p)));
      c.globalAlpha = (1 - f) * 0.43;
      brand(-w / 2, 0, w, true);
      c.globalAlpha = 0.96;
      c.fillStyle = bg;
      c.globalCompositeOperation = "source-over";
      c.filter = "brightness(0.082)";
      c.drawImage(imgs.mark, -w * 0.49, -w * 0.49, 0.98 * w, 0.98 * w);
      c.restore();
    }
    brand(-105, 0, 210, true);
  }
  function models(t) {
    let a = out(t / 0.52),
      end = ease((t - 2.38) / 0.62);
    layer(() => {
      c.globalAlpha = a;
      brand(634, 405, 172, true);
    });
    const list = providers
      .map((id, i) => ({ id, i, angle: (i * pi) / 3 + t * 0.84 - 0.5 }))
      .sort((a, b) => Math.sin(a.angle) - Math.sin(b.angle));
    for (let { id, i, angle } of list)
      layer(() => {
        let z = Math.sin(angle),
          s = (0.85 + 0.22 * z) * a;
        c.translate(
          720 + Math.cos(angle) * (517 - 492 * end),
          405 + z * 227 * (1 - end),
        );
        c.scale(s, s);
        c.globalAlpha = (0.81 + z * 0.19) * (1 - end);
        plate(-141, -40, 282, 80, 40, "#1c1e20", "#3b3e40");
        icon(id, -96, 0, 36);
        text(names[i], -65, 1, 23, white, 515);
      });
  }
  function title(top, bottom, t, inverse = false) {
    let ink = inverse ? bg : white;
    if (inverse) {
      c.fillStyle = white;
      c.fillRect(0, 0, 1440, 810);
    }
    for (let [i, line] of [top, bottom].entries())
      layer(() => {
        let p = out((t - i * 0.16) / 0.65),
          y = 350 + i * 111;
        c.beginPath();
        c.rect(0, y - 58, 1440, 118);
        c.clip();
        text(
          line,
          720,
          y + 119 * (1 - p),
          99,
          i ? (inverse ? "#62676c" : accent) : ink,
          600,
          "center",
        );
      });
  }
  function chatShot(t, x, y, scale, dx = 0, dy = 0) {
    camera(x + dx * t, y + dy * t, scale, 0);
    c.drawImage(imgs.chat, 0, 0, 1440, 810);
  }
  function draft(t) {
    let p = out(t / 0.77),
      q = ease((t - 2.08) / 1.15);
    camera(
      949 - 237 * p,
      87 + 139 * p + 89 * q,
      3.98 - 2.33 * p + 0.5 * q,
      0.016 * (1 - p),
    );
    c.drawImage(imgs.chat, 0, 0, 1440, 810);
    const lines = [133, 177, 215, 253, 277, 315, 353, 391, 428];
    for (let [i, y] of lines.entries()) {
      let w = 764 * clamp((t - 0.35 - i * 0.244) / 0.38);
      c.fillStyle = bg;
      c.fillRect(338 + w, y - 2, 764 - w, 29);
    }
  }
  function story(t) {
    let a = out(t / 0.62),
      b = ease((t - 1.1) / 0.7);
    camera(682 + 70 * b, 405, 1.06 + 0.05 * t, -0.035 * (1 - a));
    c.globalAlpha = a;
    chip("It sounds too formal.", 695, 297 + 45 * (1 - a), 48);
    c.globalAlpha = out((t - 0.5) / 0.5);
    chip("Make it sound like me.", 760, 423, 48, true);
    c.globalAlpha = out((t - 1.1) / 0.55);
    chip("Mention our Friday breakfasts.", 670, 549, 48);
  }
  function revision(t) {
    let wipe = ease((t - 0.94) / 0.84);
    let x = 720 - 40 * Math.cos(t * 1.4);
    layer(() => {
      c.beginPath();
      c.rect(0, 0, 1440, 810);
      c.clip();
      c.translate(x, 400);
      let old = "To whom it may concern,";
      text(old, 0, -38 - 65 * wipe, 79, accent, 480, "center");
      let w = c.measureText(old).width;
      c.fillStyle = white;
      c.fillRect(-w / 2, -39 - 65 * wipe, w * out((t - 0.31) / 0.64), 6);
      c.globalAlpha = wipe;
      text("Hi team,", 0, 104, 121, white, 610, "center");
    });
  }
  function highlight(t) {
    const p = ease((t - 0.2) / 1.78);
    camera(553 + 37 * p, 365, 2.82 - 0.36 * p, -0.012 + 0.012 * p);
    c.drawImage(imgs.chat, 0, 0, 1440, 810);
    c.fillStyle = "#141415dd";
    c.fillRect(0, 0, 1440, 344);
    c.fillRect(0, 385, 1440, 425);
    c.fillStyle = "#e4e6e72b";
    c.fillRect(356, 351, 424 * out(t / 1.32), 28);
  }
  function privacy(t) {
    const p = out(t / 0.66),
      q = ease((t - 1.86) / 0.86);
    for (let i = -4; i <= 4; i++)
      layer(() => {
        let y = 405 + i * 100;
        let a = Math.max(0, 1 - abs(i) * 0.21);
        c.globalAlpha = (1 - q) * a;
        let s = [
          "How do I start over?",
          "Can I afford the move?",
          "What should I ask my doctor?",
          "How do I say I’m sorry?",
          question,
          "How do I ask for help?",
          "What if I change my mind?",
          "How do I tell my family?",
          "Where do I begin?",
        ][i + 4];
        chip(
          s,
          720 +
            (i % 2 === 0 ? 1 : -1) *
              ((1 - p) * 860 + (i === 0 ? 0 : 61 * t) + 1250 * q),
          y,
          40,
          i === 0,
        );
      });
  }
  function close(t) {
    let p = out(t / 0.77),
      s = 1 + 0.38 * (1 - p) + 0.025 * Math.sin(t * 0.85);
    camera(720, 405, s);
    c.globalAlpha = p;
    brand(627, 257, 186, true);
    text("Chuk Chat", 720, 416, 90, white, 650, "center");
    text("Private. Secure. Always.", 720, 506, 37, accent, 460, "center");
    c.globalAlpha = out((t - 0.72) / 0.6);
    text("chuk.chat", 720, 664, 26, white, 530, "center");
  }
  function draw(t) {
    c.setTransform(4 / 3, 0, 0, 4 / 3, 0, 0);
    c.fillStyle = bg;
    c.fillRect(0, 0, 1440, 810);
    layer(() => {
      if (t < 3.13) intro(t);
      else if (t < 5.4) picker(t - 3.13);
      else if (t < 6.5) {
        let p = out((t - 5.4) / 0.76);
        camera(730 + 255 * p, 368 - 20 * p, 2.1 + 3.32 * p);
        c.drawImage(imgs.selected, 0, 0, 1440, 810);
        typing(question, 432, 348, 3, 2, 16);
        click(992, 350, t - 6.1);
      } else if (t < 7.3) tunnel(t - 6.5, 0.8);
      else if (t < 10.3) models(t - 7.3);
      else if (t < 12.83)
        title("Your choice of AI.", "Your conversation.", t - 10.3);
      else if (t < 15.24) {
        let d = t - 12.83;
        camera(720, 405, 1.04 + 0.04 * d);
        chip(question, 760, 279, 42);
        let p = out((d - 0.4) / 0.42);
        c.globalAlpha = p;
        brand(222, 449, 70, true);
        typing("To whom it may concern,", 317, 449, d - 0.42, 0.92, 57);
      } else if (t < 18.62) story(t - 15.24);
      else if (t < 21.12) revision(t - 18.62);
      else if (t < 24.62) draft(t - 21.12);
      else if (t < 26.58) chatShot(t - 24.62, 709, 266, 1.74, 12, 8);
      else if (t < 29.52) highlight(t - 26.58);
      else if (t < 31.18) {
        let d = t - 29.52;
        let p = out(d / 0.75);
        chatShot(d, 623 - 242 * p, 363 + 76 * p, 2.41 + 1.15 * p);
        click(440 - 86 * out(d / 0.88), 477 - 38 * out(d / 0.88), d - 0.85);
        if (d > 0.86) {
          plate(330, 396, 80, 28, 12, white);
          text("Copied", 370, 410, 13, bg, 560, "center");
        }
      } else if (t < 33.98) privacy(t - 31.18);
      else if (t < 36.45) {
        let d = t - 33.98;
        icon("square-lock02", 720, 246, 86 * out(d / 0.45));
        text("Your chats are encrypted", 720, 391, 78, white, 590, "center");
        c.globalAlpha = out((d - 0.27) / 0.57);
        text("before cloud storage.", 720, 496, 76, accent, 540, "center");
      } else close(t - 36.45);
    });
    for (let cut of [
      3.13, 5.4, 6.5, 7.3, 10.3, 12.83, 15.24, 18.62, 21.12, 24.62, 26.58,
      29.52, 31.18, 33.98, 36.45,
    ]) {
      let a = Math.exp(-abs(t - cut) * 26);
      if (a > 0.01) {
        c.fillStyle = "rgba(228,230,231," + a * 0.14 + ")";
        c.fillRect(0, 0, 1440, 810);
      }
    }
  }
  window.draw = draw;
  window.ready = Promise.all([
    document.fonts.load("550 60px Inter"),
    ...Object.entries({
      mark: "capture/logo.svg",
      word: "capture/wordmark.svg",
      chat: "capture/chat0.png",
      home: "capture/home0.png",
      selected: "capture/home1.png",
      ...Object.fromEntries(
        [...providers, "square-lock02"].map((id) => [
          id,
          "capture/" + id + ".svg",
        ]),
      ),
      ...Object.fromEntries(
        names.map((_, i) => [i + 1, "capture/picker" + (i + 1) + ".png"]),
      ),
    }).map(async ([id, url]) => {
      let img = (imgs[id] = new Image());
      img.src = url;
      await img.decode();
    }),
  ]).then(() => {
    let clock = { t: 0 };
    window.__timelines = {
      models: gsap.timeline({ paused: true }).to(clock, {
        duration: 1210 / 30,
        t: 1210 / 30,
        ease: "none",
        onUpdate: () => draw(clock.t),
      }),
    };
    draw(0);
  });
})();
