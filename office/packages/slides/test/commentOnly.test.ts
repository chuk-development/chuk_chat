/* Mode 'comment' (commenter links): read only, but comment commands run. */
import { afterEach, describe, expect, it } from 'vitest'
import { Awareness } from 'y-protocols/awareness'
import * as Y from 'yjs'

import { SlidesController } from '../src/editor/controller'
import { listComments } from '../src/model/comments'
import { SlidesModel } from '../src/model/deck'

const made: Awareness[] = []
afterEach(() => made.splice(0).forEach((a) => a.destroy()))

function commenter() {
  const doc = new Y.Doc()
  new SlidesModel(doc).init()
  const aw = new Awareness(doc)
  made.push(aw)
  const ctl = new SlidesController(doc, aw, { id: 'u2', name: 'Jonas Keller', color: '#9f1239' }, true)
  ctl.commentOnly = true
  return { ctl, doc }
}

describe('comment-only mode', () => {
  it('adds, answers and resolves comments, but no slide changes', () => {
    const { ctl, doc } = commenter()
    const slides = ctl.model.slideCount()
    ctl.run('slide.add', { layout: 'leer' })
    ctl.run('insert.text', { text: 'nein' })
    expect(ctl.model.slideCount()).toBe(slides)
    ctl.run('addComment', { text: 'Bitte prüfen' })
    const [th] = listComments(doc)
    expect(th.text).toBe('Bitte prüfen')
    ctl.run('replyComment', { id: th.id, text: 'Erledigt?' })
    ctl.run('resolveComment', { id: th.id })
    const [after] = listComments(doc)
    expect(after.replies).toHaveLength(1)
    expect(after.resolved).toBe(true)
    expect(ctl.getState().canComment).toBe(true)
  })

  it('plain read only refuses comments', () => {
    const { ctl, doc } = commenter()
    ctl.commentOnly = false
    ctl.run('addComment', { text: 'Bitte prüfen' })
    expect(listComments(doc)).toHaveLength(0)
    expect(ctl.getState().canComment).toBe(false)
  })
})
