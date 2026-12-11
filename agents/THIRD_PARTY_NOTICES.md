# Third-party notices (Agents platform)

## Hermes Agent

The memory and learning design of the Sidekicks (CHAT-279) follows Hermes
Agent: the files `MEMORY.md` and `USER.md` with `§` entries and character
budgets, the `memory` tool with add / patch / remove operations, the frozen
prompt snapshot, the review nudges, and the `skill_manage` tool. Our code
and our text are our own. Short prompt rules are paraphrased, not copied.

Files that follow the design:
`runtime/src/chuk_agents_runtime/memory_files.py`,
`runtime/src/chuk_agents_runtime/memory_migrate.py`,
`runtime/src/chuk_agents_runtime/skill_manage.py`,
`runtime/src/chuk_agents_runtime/background_review.py`.
Reference with citations: `docs/agents/HERMES_MEMORY_REFERENCE.md`.

Source: https://github.com/NousResearch/hermes-agent
(commit `01f982f2309b3e08c5d5032d715516e9083bb105`).

```
MIT License

Copyright (c) 2025 Nous Research

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

The Hermes `LICENSE` also has a fork notice about Google Cloud OAuth client
IDs. We use no Hermes credentials or client IDs, so it does not apply here.
