// DOM operations shared by a sandboxed page and the separate URL viewer.
// Inputs are data. Only the app can start a request, and the reply port has
// no authority in the app. Treat even user-picked content as untrusted.

import 'dart:convert';

/// Inject before the generated page scripts, inside the opaque-origin frame.
/// A fresh port carries the reply to each request. No ambient JS/Dart API.
const String artifactInspectorScript =
    '''
<script>
(() => {
  const run = $artifactDomOperation;
  addEventListener('message', e => {
    if (!e.isTrusted || e.source !== parent || e.ports.length !== 1 ||
        typeof e.data !== 'string' || e.data.length > 32768) return;
    e.stopImmediatePropagation();
    const port = e.ports[0];
    run(JSON.parse(e.data), result => {
      port.postMessage(JSON.stringify(result));
      port.close();
    });
  }, true);
})();
</script>''';

/// Only the Flutter web application (the wrapper's parent) can forward a
/// command to its own nested frame. Native sends from the wrapper directly.
const String artifactWebRelay = '''
<script>
addEventListener('message', e => {
  if (!e.isTrusted || parent === window || e.source !== parent ||
      e.ports.length !== 1 || typeof e.data !== 'string' ||
      e.data.length > 32768) return;
  document.querySelector('iframe').contentWindow.postMessage(e.data, '*', [e.ports[0]]);
});
</script>''';

/// Native plugins differ in how they evaluate a Promise. Return a string
/// synchronously if available, otherwise leave only the bounded reply for
/// the caller to collect. The host generates a fresh numeric request ID.
String nativeArtifactRequest(
  int id,
  Map<String, String> command, {
  required bool sandboxed,
}) {
  final String json = jsonEncode(command);
  final String send = sandboxed
      ? '''
const channel = new MessageChannel();
channel.port1.onmessage = event => {
  channel.port1.close();
  finish(event.data);
};
document.querySelector('iframe').contentWindow.postMessage(
  ${jsonEncode(json)}, '*', [channel.port2]);'''
      : '''
($artifactDomOperation)($json, result => finish(JSON.stringify(result)));''';
  return '''
(() => {
  const key = '__chukReply$id';
  const finish = value => {
    window[key] = typeof value === 'string' && value.length <= 65536 ? value : '{}';
    setTimeout(() => { delete window[key]; }, 65000);
  };
  $send
  return ${nativeArtifactRead(id)};
})()''';
}

String nativeArtifactRead(int id) =>
    '''
(() => {
  const key = '__chukReply$id';
  const reply = window[key];
  delete window[key];
  return typeof reply === 'string' && reply.length <= 65536 ? reply : '';
})()''';

/// A closed set of operations. No arbitrary JavaScript from the caller,
/// no field values, cookies, hidden fields, URLs or document source in replies.
const String artifactDomOperation = r'''
(command, reply) => {
  const fail = error => reply({ok:false, error});
  const compact = (s, n) => (s || '').replace(/\s+/g,' ').trim().slice(0,n);
  const visible = el => {
    const css = getComputedStyle(el);
    return css.visibility === 'visible' && css.opacity !== '0' &&
      el.getClientRects().length && !el.closest('[hidden],[inert],[aria-hidden=true]');
  };
  const sensitive = el => {
    if (el.closest('input[type=password i],input[type=file i],input[type=hidden i],'+
        '[autocomplete*="cc-" i],[autocomplete*=password i],[autocomplete*=one-time-code i]')) return true;
    const field = el.closest('input,textarea,select,button,label,[contenteditable],[role=textbox]');
    if (!field) return false;
    const hints = ['id','name','autocomplete','placeholder','aria-label'].map(
      key => field.getAttribute(key) || '').join(' ');
    return /password|passwd|passwort|passcode|secret|token|(?:^|[^a-z])(?:pin|otp)(?:code|[^a-z]|$)|credit.?card|card.?(?:number|expiry|holder)|cvc|cvv|iban|payment|(?:security|verification).?code|api.?key/i.test(hints)
      || (field.matches('label') && field.control && sensitive(field.control));
  };
  const selector = element => {
    const parts = [];
    for (let node = element; node; node = node.parentElement) {
      const id = node.getAttribute('id');
      if (id && id.length <= 96 && document.querySelectorAll('#' + CSS.escape(id)).length === 1) {
        parts.unshift('#' + CSS.escape(id));
        break;
      }
      let pos = 1;
      for (let prev = node.previousElementSibling; prev; prev = prev.previousElementSibling) {
        if (prev.localName === node.localName) ++pos;
      }
      parts.unshift(CSS.escape(node.localName) + ':nth-of-type(' + pos + ')');
    }
    const path = parts.join(' > ');
    return path.length <= 512 && document.querySelector(path) === element ? path : '';
  };
  const describe = el => {
    const attributes = {};
    for (const key of ['id','class','role','aria-label','type','name']) {
      const value = el.getAttribute(key);
      if (value) attributes[key] = compact(value, 96);
    }
    const text = el.closest('input,textarea,select,[contenteditable]') ||
      el.querySelector('input,textarea,select,[contenteditable]') ? '' : compact(el.innerText, 160);
    return {selector:selector(el),tag:el.localName,text,attributes};
  };
  try {
    if (command.action === 'cancel') {
      window.__chukEndSelection?.();
      return reply({ok:true});
    }
    if (command.action === 'pick') {
      window.__chukEndSelection?.();
      // Keep page styles and layout out of the inspector. In particular,
      // a transform on body must not move this viewport-relative overlay.
      const layer = document.createElement('div');
      layer.setAttribute('aria-hidden', 'true');
      layer.style.cssText = 'all:initial!important;position:fixed!important;inset:0!important;'+
        'overflow:hidden!important;pointer-events:none!important;z-index:2147483647!important';
      const mark = document.createElement('div');
      mark.style.cssText = 'position:absolute;display:none;outline:2px solid #3899ef;outline-offset:-2px';
      const tag = document.createElement('span');
      tag.style.cssText = 'position:absolute;box-sizing:border-box;width:max-content;max-width:100vw;padding:0 6px;'+
        'font:500 11px/20px system-ui,sans-serif;white-space:nowrap;overflow:hidden;'+
        'text-overflow:ellipsis;background:#3899ef;color:white';
      mark.append(tag);
      layer.attachShadow({mode:'closed'}).append(mark);
      document.documentElement.append(layer);
      let point, frame;
      const hide = () => {
        if (frame != null) cancelAnimationFrame(frame);
        frame = point = null;
        mark.style.display = 'none';
      };
      const draw = () => {
        frame = null;
        // Scrolling can put a different element under a stationary mouse.
        const el = document.elementFromPoint(point.x, point.y);
        if (!el || el === layer) return hide();
        const r = el.getBoundingClientRect();
        if (!r.width || !r.height) return hide();
        const name = el.localName.slice(0,64);
        if (tag.textContent !== name) tag.textContent = name;
        mark.style.display = 'block';
        const x = Math.max(0, Math.min(r.left, layer.clientWidth - tag.offsetWidth));
        const h = tag.offsetHeight;
        const above = r.top >= h;
        // Keep the label near the top edge of large sections. A short
        // control at the top of the viewport gets its label underneath.
        const below = r.height <= 2*h && r.bottom + h <= layer.clientHeight;
        const y = above ? r.top - h : below ? r.bottom : Math.max(0, r.top);
        Object.assign(mark.style,{left:r.left+'px',top:r.top+'px',
          width:r.width+'px',height:r.height+'px'});
        Object.assign(tag.style,{left:(x-r.left)+'px',top:(y-r.top)+'px',
          borderRadius:above ? '3px 3px 0 0' : '0 0 3px 3px'});
      };
      const redraw = () => {
        if (point && frame == null) frame = requestAnimationFrame(draw);
      };
      const hover = e => {
        point = {x:e.clientX, y:e.clientY};
        redraw();
      };
      const leave = e => { if (!e.relatedTarget) hide(); };
      const stop = e => e.stopImmediatePropagation();
      // Selecting a form control should not put a caret in it or open a
      // native select popup before the click reaches the inspector.
      const press = e => { e.preventDefault(); stop(e); };
      const end = el => {
        clearTimeout(timeout);
        hide();
        layer.remove();
        delete window.__chukEndSelection;
        for (const [name,handler] of listeners) removeEventListener(name,handler,true);
        if (!el || sensitive(el)) return fail('cancelled');
        const element = describe(el);
        return element.selector ? reply({ok:true,element}) : fail('not_found');
      };
      const select = e => {
        if (!e.isTrusted || !(e.target instanceof Element)) return;
        e.preventDefault();
        stop(e);
        end(e.target);
      };
      const escape = e => {
        if (e.key === 'Escape') { e.preventDefault(); stop(e); end(); }
      };
      const listeners = [['pointerover',hover],['pointermove',hover],['pointerout',leave],
        ['pointercancel',hide],['blur',hide],['scroll',redraw],['resize',redraw],
        ['click',select],['keydown',escape],
        ['pointerdown',stop],['pointerup',stop],['mousedown',press],['mouseup',stop]];
      for (const [name,handler] of listeners) addEventListener(name,handler,true);
      window.__chukEndSelection = () => end();
      const timeout = setTimeout(window.__chukEndSelection, 60000);
      return;
    }
    if (command.action === 'snapshot') {
      const elements = [];
      const nodes = document.querySelectorAll('h1,h2,h3,p,a,button,input,textarea,select,summary,[role],[contenteditable],[tabindex],[onclick]');
      for (const node of nodes) {
        if (!visible(node) || sensitive(node)) continue;
        const info = describe(node);
        if (info.selector) elements.push(info);
        if (elements.length === 40) break;
      }
      return reply({ok:true,elements});
    }
    if (command.action === 'scroll' && !command.selector) {
      const step = innerHeight * 0.8;
      const by = {up:-step, down:step, top:-document.documentElement.scrollHeight,
        bottom:document.documentElement.scrollHeight}[command.text || 'down'];
      if (by === undefined) return fail('invalid_element');
      scrollBy({top:by, behavior:'instant'});
      return reply({ok:true, scroll_y:Math.round(scrollY)});
    }
    if (!['click','type','submit','scroll'].includes(command.action)) return fail('unsupported');
    const matches = document.querySelectorAll(command.selector);
    if (matches.length !== 1) return fail(matches.length ? 'ambiguous' : 'not_found');
    const el = matches[0];
    const link = el.closest('a[href]');
    if (!visible(el) || sensitive(el) || el.closest(':disabled,[aria-disabled=true]') ||
        (link && (link.hasAttribute('download') || (!link.getAttribute('href').startsWith('#') &&
          !['http:', 'https:'].includes(link.protocol))))) return fail('blocked');
    const element = describe(el);
    if (!element.selector) return fail('not_found');
    el.scrollIntoView({block:'center', inline:'nearest'});
    if (command.action === 'scroll') {
      // scrollIntoView above already moved the element into view.
    } else if (command.action === 'click') {
      el.click();
    } else if (command.action === 'submit') {
      // Enter in a search box or a form field: submit its form the way the
      // browser does; without a form, send the Enter key events.
      const form = el.form || el.closest('form');
      if (el.matches('button,input[type=submit i],input[type=image i]')) {
        el.click();
      } else if (form) {
        el.focus();
        if (form.requestSubmit) form.requestSubmit(); else form.submit();
      } else {
        el.focus();
        for (const type of ['keydown','keypress','keyup']) {
          el.dispatchEvent(new KeyboardEvent(type, {key:'Enter', code:'Enter',
            keyCode:13, which:13, bubbles:true, cancelable:true}));
        }
      }
    } else {
      if (!(el instanceof HTMLTextAreaElement || (el instanceof HTMLInputElement &&
          ['text','search','email','url','tel','number'].includes(el.type))) ||
          el.readOnly) return fail('blocked');
      el.focus();
      const prototype = el instanceof HTMLTextAreaElement ?
        HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      Object.getOwnPropertyDescriptor(prototype, 'value').set.call(el, command.text);
      el.dispatchEvent(new Event('input',{bubbles:true}));
      el.dispatchEvent(new Event('change',{bubbles:true}));
    }
    reply({ok:true,element});
  } catch (_) { fail('invalid_element'); }
}
''';
