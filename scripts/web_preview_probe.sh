#!/usr/bin/env bash
# Headless check of keyboard focus between Flutter and the Linux web preview
# (CHAT-296). Runs only on a private Xvfb display, never on the desktop.
# Build tool/web_preview_probe.dart first (see the header of that file).
# Usage: scripts/web_preview_probe.sh [--url URL] [bundle-directory] [shot-prefix]
# --url only opens URL and saves <shot-prefix>_page.png (rendering check).
# Steps: open a local page with a big text field in the preview, type into
# it, click the Flutter text field on the left, type again, click back into
# the page, type again. Then start a chat from the page with Ctrl+N and
# type into the composer without a mouse click.
set -euo pipefail
url=
if [[ ${1:-} == --url ]]; then url=$2; shift 2; fi
app=$(realpath "${1:-build/linux/x64/release/bundle}/chuk_chat")
shot=${2:-}
[[ -x "$app" ]] || { echo "Build tool/web_preview_probe.dart first." >&2; exit 2; }
root=$(mktemp -d)
cleanup() {
  # The private D-Bus session can exit just before its FUSE mounts go away.
  for _ in {1..30}; do
    if ! mountpoint -q "$root/run/doc" && ! mountpoint -q "$root/run/gvfs"; then
      break
    fi
    sleep .1
  done
  rm -rf --one-file-system -- "$root"
}
trap cleanup EXIT
mkdir -m 700 "$root"/{home,run,tmp}
# A private home: none of the live session's data, sockets or settings.
# Copy only the GTK theme settings, so WebKit draws with the same theme.
if [[ -f $HOME/.config/gtk-3.0/settings.ini ]]; then
  mkdir -p "$root/home/.config/gtk-3.0"
  cp "$HOME/.config/gtk-3.0/settings.ini" "$root/home/.config/gtk-3.0/"
  [[ -d $HOME/.themes ]] && ln -s "$HOME/.themes" "$root/home/.themes"
fi
env -i HOME="$root/home" XDG_RUNTIME_DIR="$root/run" TMPDIR="$root/tmp" \
  PATH=/usr/bin:/bin LANG=C.UTF-8 PROBE_WAIT="${PROBE_WAIT:-12}" PROBE_CLICK="${PROBE_CLICK:-}" CHUK_MULTI_INSTANCE=1 xvfb-run -a -s '-screen 0 1500x900x24 -nolisten tcp' \
  dbus-run-session -- python3 - "$app" "$root" "$shot" "$url" <<'PY'
import http.server, os, subprocess, sys, threading, time, urllib.parse

app, root, shot, only_url = sys.argv[1:5]
page_values = ['']
PAGE = b"""<!doctype html><html><body style="margin:0;background:#fff">
<input id=q placeholder=page style="position:fixed;left:5%;top:30%;width:90%;height:40%;font-size:30px">
<script>q.addEventListener('input',()=>fetch('/log?v='+encodeURIComponent(q.value)));</script>
</body></html>"""

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        if url.path == '/log':
            page_values.append(urllib.parse.parse_qs(url.query).get('v', [''])[0])
        self.send_response(200)
        self.send_header('Content-Type', 'text/html')
        self.end_headers()
        self.wfile.write(PAGE)

    def log_message(self, *args):
        pass

server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
port = server.server_address[1]
log = open(os.path.join(root, 'app.log'), 'w+')
proc = subprocess.Popen([app], stdout=log, stderr=subprocess.STDOUT)


def xdo(*args):
    subprocess.run(['xdotool', *args], check=True)


def composer():
    log.seek(0)
    lines = [l for l in log.read().splitlines() if 'CHUK_PROBE_COMPOSER' in l]
    return lines[-1].split('CHUK_PROBE_COMPOSER', 1)[1].strip() if lines else ''


def snap(name):
    if shot:
        subprocess.run(['import', '-window', 'root', f'{shot}_{name}.png'])


def click_type(x, y, text):
    xdo('mousemove', str(x), str(y), 'click', '1')
    time.sleep(.6)
    xdo('type', '--delay', '40', text)
    time.sleep(1)


failed = False
try:
    for _ in range(100):
        found = subprocess.run(['xdotool', 'search', '--onlyvisible', '--pid', str(proc.pid)],
                               capture_output=True, text=True).stdout.split()
        if found:
            break
        time.sleep(.2)
    else:
        sys.exit('no window')
    win = found[0]
    xdo('windowmove', win, '0', '0')
    xdo('windowsize', win, '1500', '900')
    time.sleep(5)
    # An empty preview focuses its address field.
    if only_url:
        xdo('type', '--delay', '30', only_url)
        xdo('key', 'Return')
        time.sleep(int(os.environ.get("PROBE_WAIT", "12")))
        snap('page')
        # PROBE_CLICK="x,y" clicks once more (a consent banner) and snaps again.
        if os.environ.get('PROBE_CLICK'):
            x, y = os.environ['PROBE_CLICK'].split(',')
            xdo('mousemove', x, y, 'click', '1')
            time.sleep(6)
            snap('clicked')
        sys.exit(0)
    xdo('type', '--delay', '30', f'127.0.0.1:{port}/')
    xdo('key', 'Return')
    time.sleep(5)
    snap('loaded')
    steps = [
        ('page', 1050, 450, 'aaa'),
        ('composer', 300, 450, 'bbb'),
        ('page', 1050, 450, 'ccc'),
        ('composer', 300, 450, 'ddd'),
    ]
    want = {'page': [], 'composer': []}
    for target, x, y, text in steps:
        click_type(x, y, text)
        want[target].append(text)
        got_page, got_composer = page_values[-1], composer()
        # WebKit may put the caret back where it was: compare the pieces.
        ok = all(len(got) == sum(map(len, parts)) and all(p in got for p in parts)
                 for got, parts in ((got_page, want['page']),
                                    (got_composer, want['composer'])))
        failed |= not ok
        print(f"{'PASS' if ok else 'FAIL'} after typing {text!r} into {target}: "
              f"page={got_page!r} composer={got_composer!r}")
    snap('end')
    xdo('key', 'ctrl+b', 'ctrl+k')
    time.sleep(.5)
    xdo('mousemove', '1050', '450', 'click', '1')
    time.sleep(.5)
    xdo('key', 'ctrl+n')
    time.sleep(.5)
    xdo('type', '--delay', '40', 'fresh')
    time.sleep(.7)
    log.seek(0)
    output = log.read()
    for action in ('SIDEBAR', 'SEARCH', 'NEW_CHAT'):
        count = output.count('CHUK_PROBE_' + action)
        failed |= count != 1
        print(f"{'PASS' if count == 1 else 'FAIL'} {action} fired {count} time(s)")
    ok = composer() == 'fresh' and page_values[-1] == got_page
    failed |= not ok
    print(f"{'PASS' if ok else 'FAIL'} Ctrl+N from WebKit returns typing to Flutter")
    snap('new_chat')
    # Give a real page input focus before picking it. A Flutter caret alone
    # is no proof GTK stopped delivering keys to that input.
    xdo('mousemove', '1050', '450', 'click', '1')
    time.sleep(.3)
    # Hover alone leaves focus on the Flutter side. Escape must disarm the
    # tool, so the following click on the toolbar starts a fresh selection.
    xdo('mousemove', '1410', '21', 'click', '1')
    time.sleep(.6)
    xdo('mousemove', '1050', '450')
    time.sleep(.3)
    xdo('key', 'Escape')
    time.sleep(.5)
    xdo('mousemove', '1410', '21', 'click', '1')
    time.sleep(.6)
    xdo('mousemove', '1050', '450')
    time.sleep(.3)
    snap('inspect')
    xdo('click', '1')
    for _ in range(50):
        time.sleep(.1)
        log.seek(0)
        if 'CHUK_PROBE_PICKED' in log.read():
            break
    xdo('type', '--delay', '40', 'picked')
    time.sleep(.7)
    log.seek(0)
    ok = (log.read().count('CHUK_PROBE_PICKED') == 1 and
          composer() == 'picked' and page_values[-1] == got_page)
    failed |= not ok
    print(f"{'PASS' if ok else 'FAIL'} Escape cancels, picking an input returns typing to Flutter")
    snap('picked')
finally:
    proc.terminate()
    try:
        proc.wait(5)
    except subprocess.TimeoutExpired:
        proc.kill()
    if failed:
        log.seek(0)
        print(log.read()[-3000:], file=sys.stderr)
sys.exit(1 if failed else 0)
PY
