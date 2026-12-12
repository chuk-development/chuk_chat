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
      const mark = document.createElement('div');
      mark.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483647;'+
        'outline:2px solid #337af0;background:rgba(51,122,240,.12);display:none';
      document.body.append(mark);
      const hover = e => {
        if (!(e.target instanceof Element)) return;
        const r = e.target.getBoundingClientRect();
        Object.assign(mark.style,{display:'block',left:r.x+'px',top:r.y+'px',
          width:r.width+'px',height:r.height+'px'});
      };
      const stop = e => e.stopImmediatePropagation();
      const end = el => {
        clearTimeout(timeout);
        mark.remove();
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
      const listeners = [['pointermove',hover],['click',select],['keydown',escape],
        ['pointerdown',stop],['pointerup',stop],['mousedown',stop],['mouseup',stop]];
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
