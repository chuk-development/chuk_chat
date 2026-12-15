import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/artifacts/html/artifact_dom.dart';

bool _hasNode() {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void main() {
  test(
    'the picker tracks the pointer, clips the tag and cleans up on exit',
    () async {
      final result = await Process.run('node', [
        '-e',
        'const run = $artifactDomOperation;\n$_fixture',
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
    },
    skip: !_hasNode(),
  );
}

// Exercise the injected operation with deterministic CSS pixel measurements.
// No browser, network, or Node packages are required.
const _fixture = r'''
const assert = require('node:assert/strict');
const window = {};
const handlers = new Map();
const addEventListener = (name, fn) => handlers.set(name, fn);
const removeEventListener = (name, fn) => {
  assert.equal(handlers.get(name), fn);
  handlers.delete(name);
};
function fire(name, event = {}) {
  handlers.get(name)({preventDefault(){}, stopImmediatePropagation(){}, ...event});
}
let pending = null;
const requestAnimationFrame = fn => {
  assert.equal(pending, null);
  pending = fn;
  return 0;
};
const cancelAnimationFrame = () => { pending = null; };
function paint() {
  const fn = pending;
  pending = null;
  fn();
}

class Element {
  style = {};
  clientWidth = 240;
  clientHeight = 120;
  offsetWidth = 50;
  offsetHeight = 20;
  setAttribute() {}
  attachShadow() {return this;}
  append(child) {this.child = child;}
  remove() {this.removed = true;}
  getBoundingClientRect() {return this.rect;}
}
const hit = new Element();
const document = {
  documentElement: new Element(),
  createElement: () => new Element(),
  elementFromPoint: (x, y) => x === 210 && y === 50 ? hit : null,
};
const replies = [];
const pick = () => run({action:'pick'}, result => replies.push(result));
pick();
const layer = document.documentElement.child;
const mark = layer.child;
const tag = mark.child;
let prevented = false;
fire('mousedown', {preventDefault(){ prevented = true; }});
assert.equal(prevented, true);
const position = () => [
  parseFloat(mark.style.left) + parseFloat(tag.style.left),
  parseFloat(mark.style.top) + parseFloat(tag.style.top)
];

hit.localName = 'button';
hit.rect = {left:200, top:45, bottom:65, width:40, height:20};
fire('pointermove', {clientX:210, clientY:50});
fire('resize');
paint();
assert.equal(tag.textContent, 'button');
assert.deepEqual(position(), [190, 25]);
assert.equal(mark.style.width, '40px');

hit.rect = {left:180, top:13, bottom:52, width:50, height:39};
fire('resize');
paint();
assert.deepEqual(position(), [180, 52]);

hit.localName = 'div';
hit.rect = {left:-30, top:-60, bottom:190, width:320, height:250};
fire('scroll');
paint();
assert.equal(tag.textContent, 'div');
assert.deepEqual(position(), [0, 0]);
fire('pointerout');
assert.equal(mark.style.display, 'none');

fire('pointermove', {clientX:210, clientY:50});
fire('click', {isTrusted:false, target:hit});
assert.equal(replies.length, 0);
fire('keydown', {key:'Escape'});
assert.equal(pending, null);
assert.equal(layer.removed, true);
assert.equal(handlers.size, 0);
assert.deepEqual(replies, [{ok:false, error:'cancelled'}]);

pick();
run({action:'cancel'}, result => assert.deepEqual(result, {ok:true}));
assert.equal(document.documentElement.child.removed, true);
assert.equal(handlers.size, 0);

// Only the selected element goes into the reply, never the temporary tag.
pick();
const CSS = {escape: value => value};
hit.getAttribute = key => key === 'id' ? 'hero' : null;
hit.closest = hit.querySelector = () => null;
document.querySelector = selector => selector === '#hero' ? hit : null;
document.querySelectorAll = () => [hit];
fire('click', {isTrusted:true, target:hit});
assert.equal(replies.at(-1).element.selector, '#hero');
assert.equal(document.documentElement.child.removed, true);
assert.equal(handlers.size, 0);
''';
