// CHAT-280: what a file in an agent's container is, from its path.
import 'package:flutter_test/flutter_test.dart';

import 'package:chuk_chat/features/agents/files/workspace_files.dart';

void main() {
  test('groups follow folders, not a fixed file list', () {
    expect(workspaceGroupOf('skills/typst/SKILL.md'), WorkspaceGroup.skills);
    expect(
      workspaceGroupOf('skills/typst/templates/letter.md'),
      WorkspaceGroup.skills,
    );
    expect(workspaceGroupOf('a/skills/x/SKILL.md'), WorkspaceGroup.skills);
    // A file straight in skills/ is not a skill: a skill is a folder.
    expect(workspaceGroupOf('skills/README.md'), WorkspaceGroup.files);
    expect(workspaceGroupOf('memory/soul.md'), WorkspaceGroup.memory);
    expect(workspaceGroupOf('memories/MEMORY.md'), WorkspaceGroup.memory);
    expect(workspaceGroupOf('SOUL.md'), WorkspaceGroup.memory);
    expect(workspaceGroupOf('USER.md'), WorkspaceGroup.memory);
    expect(workspaceGroupOf('transcript/a.md'), WorkspaceGroup.transcripts);
    expect(workspaceGroupOf('notes/todo.md'), WorkspaceGroup.files);
    expect(workspaceGroupOf('deep/SKILL.md'), WorkspaceGroup.files);
  });

  test('a skill is defined by the SKILL.md right in its folder', () {
    expect(skillFolderOf('skills/typst/SKILL.md'), 'skills/typst');
    expect(skillFolderOf('skills/typst/a/b.md'), 'skills/typst');
    expect(isSkillMain('skills/typst/SKILL.md'), isTrue);
    expect(isSkillMain('skills/typst/a/SKILL.md'), isFalse);
    expect(isSkillMain('notes/SKILL.md'), isFalse);
  });

  test('frontmatter gives the name and description', () {
    const String text =
        '---\n'
        'name: song-identify\n'
        'description: "Find the song in a video: download, fingerprint."\n'
        'metadata:\n'
        '  version: "1.0"\n'
        '---\n\n# Body\n';
    final SkillInfo info = parseSkillFrontmatter(text);
    expect(info.name, 'song-identify');
    expect(
      info.description,
      'Find the song in a video: download, fingerprint.',
    );

    final SkillInfo folded = parseSkillFrontmatter(
      '---\nname: x\ndescription: >\n  one line\n  and two\n---\n',
    );
    expect(folded.description, 'one line and two');
    expect(parseSkillFrontmatter('# no frontmatter').name, isNull);
  });

  test('names read as titles', () {
    expect(humanizeName('song-identify'), 'Song identify');
    expect(humanizeName('typst'), 'Typst');
    expect(humanizeName('My Skill'), 'My Skill');
  });

  test('transcript titles drop ids and take the roster name', () {
    expect(
      transcriptTitle('transcript/local-OSS-Models-7-80452299aa11.md'),
      'OSS Models 7',
    );
    expect(
      transcriptTitle('transcript/host-cowork-host-8c22b750ab12.md'),
      'Cowork',
    );
    expect(
      transcriptTitle(
        'transcript/${transcriptSlug('host:abc@xyz')}.md',
        agentNames: <String, String>{transcriptSlug('host:abc@xyz'): 'Nova'},
      ),
      'Nova',
    );
    expect(transcriptSlug('host:abc@xyz'), 'host-abc-xyz');
  });

  test('the viewer gets the file as itself', () {
    expect(
      viewerMarkdownFor('skills/a/SKILL.md', '---\nname: a\n---\n# A'),
      '```yaml\nname: a\n```\n\n# A',
    );
    expect(viewerMarkdownFor('notes/n.md', '# N'), '# N');
    expect(
      viewerMarkdownFor('run.py', 'print(1)'),
      '**File: run.py**\n\n```\nprint(1)\n```',
    );
    expect(isViewerTextFile('a.md'), isTrue);
    expect(isViewerTextFile('a.pdf'), isFalse);
    expect(isViewerTextFile('a.html'), isFalse);
  });
}
