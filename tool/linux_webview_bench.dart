// Build on Linux with flutter build linux --release --no-pub
//   --dart-define-from-file=.env --target tool/linux_webview_bench.dart
// Run the compiled bundle with scripts/linux_webview_bench.sh.
// After the benchmark rebuild lib/main.dart before installing a normal app.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import 'package:chuk_chat/core/diagnostics/linux_renderer_info.dart';
import 'package:chuk_chat/features/artifacts/preview/html_artifact_view.dart';

/// Exercise the same native view, sandbox and inspector as a chat page, with
/// no account or external service. The marker is also sampled independently
/// on the virtual X11 display to detect callbacks that never reached paint.
Future<void> main() async {
  final preview = ArtifactPreviewController();
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      // GTK needs an actual Flutter background frame below its native
      // overlay, exactly like the chat's coloured side panel.
      child: ColoredBox(
        color: const Color(0xff17191c),
        child: Center(
          child: SizedBox(
            width: 900,
            height: 640,
            child: HtmlArtifactView(controller: preview, html: _workloads),
          ),
        ),
      ),
    ),
  );
  final deadline = Stopwatch()..start();
  await WidgetsBinding.instance.endOfFrame;
  final renderer = await LinuxRendererInfo.get();
  stdout.writeln('CHUK_BENCH_RENDERER ${jsonEncode(renderer?.toMap())}');
  // Leave the actual samples free of Dart/JS traffic.
  await Future<void>.delayed(const Duration(seconds: 21));
  while (deadline.elapsed < const Duration(seconds: 50)) {
    if (preview.ready) {
      final result = await preview.run('snapshot');
      final rows = result['elements'];
      if (rows is List) {
        final output = {
          for (final row in rows.whereType<Map>()) row['selector']: row['text'],
        };
        if (output['#done'] == 'finished') {
          stdout.writeln('CHUK_BENCH_PAGE ${jsonEncode(output)}');
          await stdout.flush();
          exit(0);
        }
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  stderr.writeln('CHUK_BENCH_TIMEOUT ready=${preview.ready}');
  exit(1);
}

const _workloads = r'''
<!doctype html>
<style>
  body { margin:0; background:#10141a; color:white; font:14px monospace }
  canvas { position:absolute; inset:0 }
  #dot { position:absolute; border-radius:50%; width:50px; height:50px;
         top:40%; left:45%; background:#63e6cb }
  #marker { position:absolute; left:45%; width:10%; top:0; bottom:0 }
</style>
<canvas id="canvas" width="900" height="640"></canvas>
<div id="dot"></div><div id="marker"></div>
<h1 id="done">running</h1>
<p id="viewport"></p><p id="simple"></p><p id="canvas2d"></p><p id="webgl"></p>
<script>
const el = id => document.getElementById(id);
el('viewport').textContent = [innerWidth,innerHeight,devicePixelRatio].join('x');
const ctx = el('canvas').getContext('2d');
const dot = el('dot'), marker = el('marker');
function run(busy, next) {
  let start, previous, first;
  const intervals = [];
  function step() {
    const t = performance.now();
    start ??= t;
    if (busy) {
      ctx.fillStyle = '#10141a';
      ctx.fillRect(0,0,900,640);
      for (let i=0; i<500; i++) {
        const a = i * 0.03 + t * 0.001;
        ctx.fillStyle = i % 2 ? '#0ab9acbb' : '#dd951abb';
        ctx.beginPath();
        ctx.arc(450 + 415*Math.cos(a+i),320 + 290*Math.sin(a+i*0.25),
                4 + i%13,0,2*Math.PI);
        ctx.fill();
      }
    }
    dot.style.transform = 'translateX('+320*Math.sin(t/350)+'px)';
    if (t-start >= 2000) {
      first ??= t;
      if (previous != null) intervals.push(t - previous);
      previous = t;
      marker.style.background = 'rgb(173,'+(busy?133:66)+','+(intervals.length%256)+')';
      if (t-first >= 8000) {
        const n = intervals.length;
        intervals.sort((a,b) => a-b);
        const pct = p => +intervals[Math.ceil(p*n)-1].toFixed(2);
        el(busy?'canvas2d':'simple').textContent = JSON.stringify({
          frames:n, ms:Math.round(t-first), fps:+(1000*n/(t-first)).toFixed(2),
          p50:pct(.50), p95:pct(.95), over25:intervals.filter(d=>d>25).length,
          over50:intervals.filter(d=>d>50).length
        });
        requestAnimationFrame(() => { marker.style.background='transparent'; next(); });
        return;
      }
    }
    requestAnimationFrame(step);
  }
  requestAnimationFrame(step);
}
run(false, () => run(true, () => {
  let renderer = 'unavailable';
  try {
    const gl = document.createElement('canvas').getContext('webgl');
    const info = gl && gl.getExtension('WEBGL_debug_renderer_info');
    if (gl) renderer = gl.getParameter(info ? info.UNMASKED_RENDERER_WEBGL : gl.RENDERER);
  } catch (_) {}
  el('webgl').textContent = renderer;
  el('done').textContent = 'finished';
}));
</script>
''';
