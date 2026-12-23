// Shared hostile payloads for the malicious-file corpus (docs, sheets, slides).
// Kept identical in office/packages/{docs,sheets,slides}/test/fixtures/malicious/.

/** XML with an internal DTD that expands to about 3 GB ("billion laughs"). */
export const BILLION_LAUGHS_DTD =
  '<!DOCTYPE lolz [<!ENTITY lol "lol">' +
  Array.from({ length: 9 }, (_, i) => `<!ENTITY lol${i + 1} "${`&lol${i || ''};`.repeat(10)}">`).join('') +
  '<!ENTITY xxe SYSTEM "file:///etc/passwd">]>'

/** A PNG header that claims 30000 x 30000 pixels (3.6 GB RGBA when decoded). */
export function hugePng(w = 30000, h = 30000) {
  const b = new Uint8Array(64)
  b.set([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52])
  const dv = new DataView(b.buffer)
  dv.setUint32(16, w)
  dv.setUint32(20, h)
  b.set([8, 6, 0, 0, 0], 24)
  return b
}

export const SVG_SCRIPT = `<?xml version="1.0"?>
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="100" onload="window.__pwned='svg-onload'">
  <script>window.__pwned='svg-script'</script>
  <rect width="100" height="100" fill="url(https://evil.example/x)" onclick="window.__pwned=1"/>
  <circle cx="50" cy="50" r="40" fill="#2563eb"/>
  <foreignObject width="100" height="100"><iframe xmlns="http://www.w3.org/1999/xhtml" src="javascript:window.__pwned='fo'"></iframe></foreignObject>
  <a xlink:href="javascript:window.__pwned='a'"><text x="10" y="20">klick</text></a>
  <image href="https://evil.example/track.png" width="10" height="10"/>
  <use href="https://evil.example/sprite.svg#x"/>
  <set attributeName="href" to="javascript:window.__pwned='set'"/>
  <animate attributeName="href" values="javascript:alert(1)"/>
  <style>@import url(https://evil.example/x.css); circle { fill: url(https://evil.example/y) }</style>
</svg>`

/** HTML (and Markdown, which keeps raw HTML) with the usual script vectors. */
export const XSS_HTML = `<h1>Titel</h1>
<p>Text <img src=x onerror="window.__pwned='img-onerror'"> nach dem Bild</p>
<p><a href="javascript:window.__pwned='js-link'">js</a> <a href="JaVaScRiPt&colon;window.__pwned=2">enc</a>
<a href=" java&#x09;script:window.__pwned=3">tab</a> <a href="vbscript:msgbox(1)">vb</a>
<a href="data:text/html,<script>window.__pwned=4</script>">data</a> <a href="file:///etc/passwd">file</a>
<a href="https://chuk.chat/ok">gut</a> <a href="mailto:a@b.de">mail</a></p>
<svg onload="window.__pwned='svg'"><circle r="5"/></svg>
<iframe srcdoc="<script>parent.__pwned='srcdoc'</script>"></iframe>
<object data="javascript:window.__pwned=5"></object><embed src="javascript:window.__pwned=6">
<form action="javascript:window.__pwned=7"><button formaction="javascript:1">x</button></form>
<details open ontoggle="window.__pwned='toggle'"><summary>s</summary></details>
<p style="background:url(https://evil.example/track)">stil</p>
<math><mtext><img src=x onerror="window.__pwned='math'"></mtext></math>
<img src="data:image/svg+xml;base64,${typeof btoa === 'function' ? btoa('<svg xmlns="http://www.w3.org/2000/svg" onload="window.__pwned=8"><script>window.__pwned=9</script></svg>') : Buffer.from('<svg xmlns="http://www.w3.org/2000/svg" onload="window.__pwned=8"><script>window.__pwned=9</script></svg>').toString('base64')}">
<noscript><p title="</noscript><img src=x onerror=window.__pwned='mxss'>"></p></noscript>
<script>window.__pwned='script'</script>`
