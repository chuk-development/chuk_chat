import { readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'

import { expect, it } from 'vitest'

import { renderCommandsMarkdown } from './markdown'

const file = path.resolve(import.meta.dirname, '../../COMMANDS.md')

it('COMMANDS.md matches the command maps', () => {
  const md = renderCommandsMarkdown()
  if (process.env.UPDATE) writeFileSync(file, md)
  expect(readFileSync(file, 'utf8')).toBe(md)
})
