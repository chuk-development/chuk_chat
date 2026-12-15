part of 'chat_documents_panel.dart';

class _ExplorerOptions {
  String query = '';
  String scope = 'All';
  List<String> folder = [];
  bool grid = false;

  /// Groups the reader folded away. Kept across rebuilds and reads, so the
  /// list comes back the way it was left.
  final Set<WorkspaceGroup> collapsed = <WorkspaceGroup>{};

  /// Skill folders whose other files are shown under the skill.
  final Set<String> openSkills = <String>{};
}

/// The three scopes, and the words the phone puts on the switch. The stored
/// value stays what the panel has always stored; only the label is short
/// enough for a segment at 360 px.
const List<String> _kScopes = <String>['All', 'Saved', 'Workspace'];
const List<String> _kScopeLabels = <String>['All', 'Saved', 'Files'];

/// The order and the words of the container's groups.
const List<WorkspaceGroup> _kGroups = <WorkspaceGroup>[
  WorkspaceGroup.skills,
  WorkspaceGroup.memory,
  WorkspaceGroup.transcripts,
  WorkspaceGroup.files,
];

String _groupTitle(WorkspaceGroup group) => switch (group) {
  WorkspaceGroup.skills => 'Skills',
  WorkspaceGroup.memory => 'Memory',
  WorkspaceGroup.transcripts => 'Transcripts',
  WorkspaceGroup.files => 'Files',
};

/// What a row says about a document: its title, its second line, the tile.
/// One place, so the list, the grid and the reader's title never disagree.
class _FileLabels {
  const _FileLabels({
    this.agentNames = const <String, String>{},
    this.skillInfo,
  });

  final Map<String, String> agentNames;
  final SkillInfo? Function(Map<String, dynamic> doc)? skillInfo;

  static String _path(Map<String, dynamic> doc) => '${doc['path'] ?? ''}';

  static bool _isFile(Map<String, dynamic> doc) => doc['kind'] == 'file';

  WorkspaceGroup? group(Map<String, dynamic> doc) =>
      _isFile(doc) ? workspaceGroupOf(_path(doc)) : null;

  /// The skill's name: its frontmatter `name`, else its folder.
  String skillTitle(Map<String, dynamic> doc) {
    final String folder = skillFolderOf(_path(doc)) ?? _path(doc);
    final String name = skillInfo?.call(doc)?.name ?? folder.split('/').last;
    return humanizeName(name);
  }

  String title(Map<String, dynamic> doc) {
    if (!_isFile(doc)) return '${doc['title']}';
    final String path = _path(doc);
    if (isSkillMain(path)) return skillTitle(doc);
    if (workspaceGroupOf(path) == WorkspaceGroup.transcripts) {
      return transcriptTitle(path, agentNames: agentNames);
    }
    return '${doc['title'] ?? path}';
  }

  /// The full name, for the tooltip and a long press.
  String tooltip(Map<String, dynamic> doc) {
    final String path = _path(doc);
    return _isFile(doc) && path.isNotEmpty ? path : title(doc);
  }

  /// The second line. [grouped] rows sit under a group heading, which
  /// already says what the folder would.
  String detail(Map<String, dynamic> doc, {bool grouped = false}) {
    if (!_isFile(doc)) {
      return <String>[_kindLabel(doc), ?documentFreshness(doc)].join(' · ');
    }
    final String path = _path(doc);
    final WorkspaceGroup kind = workspaceGroupOf(path);
    if (grouped && isSkillMain(path)) {
      final String? description = skillInfo?.call(doc)?.description;
      if (description != null) return description;
    }
    String? where = _folderLabel(path);
    final String? folder = skillFolderOf(path);
    if (grouped &&
        kind == WorkspaceGroup.skills &&
        !isSkillMain(path) &&
        folder != null) {
      final String inner = path.substring(folder.length + 1);
      where = _folderLabel(inner);
    } else if (grouped &&
        (kind == WorkspaceGroup.memory || kind == WorkspaceGroup.transcripts) &&
        path.split('/').length <= 2) {
      where = null;
    }
    return <String>[
      ?where,
      ?_sizeLabel(doc),
      ?documentFreshness(doc),
    ].join(' · ');
  }

  /// The tile: the file's own kind for a plain file, a glyph that says what
  /// the file is to the agent for a skill, a memory file and a transcript.
  _KindTile tile(Map<String, dynamic> doc, {bool selected = false}) {
    final String path = _path(doc);
    if (_isFile(doc)) {
      if (isSkillMain(path)) {
        return _KindTile(
          kind: FileKind.code,
          glyph: HugeIcons.puzzle,
          selected: selected,
        );
      }
      switch (workspaceGroupOf(path)) {
        case WorkspaceGroup.memory:
          return _KindTile(
            kind: FileKind.book,
            glyph: HugeIcons.aiBrain01,
            selected: selected,
          );
        case WorkspaceGroup.transcripts:
          return _KindTile(
            kind: FileKind.data,
            glyph: HugeIcons.chatting01,
            selected: selected,
          );
        case WorkspaceGroup.skills:
        case WorkspaceGroup.files:
          break;
      }
    }
    final FileKind kind = _documentKind(doc);
    return _KindTile(kind: kind, glyph: kind.glyph, selected: selected);
  }

  /// Everything a search may match: the shown title, the file name, the
  /// path and, for a skill, its description.
  String searchText(Map<String, dynamic> doc) {
    final String path = _path(doc);
    return <String>[
      title(doc),
      '${doc['title'] ?? ''}',
      path,
      if (isSkillMain(path)) ?skillInfo?.call(doc)?.description,
    ].join(' ').toLowerCase();
  }
}

/// One line of the list.
sealed class _Entry {
  const _Entry();
}

/// "Saved in this chat" / "Nova's container": where the rows below live.
class _SectionEntry extends _Entry {
  const _SectionEntry(this.title, this.count);
  final String title;
  final int count;
}

/// A foldable group of the container: Skills, Memory, Transcripts, Files.
class _GroupEntry extends _Entry {
  const _GroupEntry(this.group, this.count, {required this.expanded});
  final WorkspaceGroup group;
  final int count;
  final bool expanded;
}

class _DocEntry extends _Entry {
  const _DocEntry(
    this.doc, {
    this.grouped = false,
    this.skillFolder,
    this.childCount = 0,
    this.open = false,
    this.child = false,
  });
  final Map<String, dynamic> doc;
  final bool grouped;

  /// The skill folder of a skill row or of a file inside a skill.
  final String? skillFolder;

  /// Files of the skill besides its SKILL.md (skill rows only).
  final int childCount;
  final bool open;

  /// A file of an open skill, drawn indented under it.
  final bool child;
}

class _FolderEntry extends _Entry {
  const _FolderEntry(this.name, this.count);
  final String name;
  final int count;
}

/// A view of the real catalog, never a second filesystem or fabricated tree.
class _DocumentExplorer extends StatefulWidget {
  const _DocumentExplorer({
    required this.documents,
    required this.owner,
    required this.selectedId,
    required this.onSelect,
    required this.options,
    this.labels = const _FileLabels(),
    this.phone = false,
    this.topInset = 0,
    this.banner,
  });
  final List<Map<String, dynamic>> documents;
  final String owner;
  final String? selectedId;
  final ValueChanged<Map<String, dynamic>> onSelect;
  final _ExplorerOptions options;
  final _FileLabels labels;

  /// The full-screen form: one scroller that carries its own header, so the
  /// search field and the switch travel up behind the veil with the rows
  /// instead of sitting in a band of their own.
  final bool phone;

  /// Room the floating bar takes at the top of that scroller.
  final double topInset;

  /// A message that belongs to the list (a failed read, say), scrolling with
  /// it rather than cutting across the top of the screen.
  final Widget? banner;

  @override
  State<_DocumentExplorer> createState() => _DocumentExplorerState();
}

class _DocumentExplorerState extends State<_DocumentExplorer> {
  _ExplorerOptions get options => widget.options;
  _FileLabels get labels => widget.labels;
  late final _search = TextEditingController(text: options.query);

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<String> _parts(Map<String, dynamic> doc) =>
      '${doc['path'] ?? doc['title'] ?? ''}'
          .split('/')
          .where((part) => part.isNotEmpty && part != '.')
          .toList();

  void _setScope(String scope) => setState(() {
    options.scope = scope;
    options.folder = [];
  });

  /// The folder view of the Files scope: the folders and files directly in
  /// [options.folder].
  List<_Entry> _folderEntries() {
    final files = <_Entry>[];
    final folders = <String, int>{};
    for (final doc in widget.documents) {
      if (doc['kind'] != 'file') continue;
      final path = _parts(doc);
      if (path.length <= options.folder.length) continue;
      var matches = true;
      for (var i = 0; i < options.folder.length; i++) {
        if (path[i] != options.folder[i]) matches = false;
      }
      if (!matches) continue;
      if (path.length > options.folder.length + 1) {
        final child = path[options.folder.length];
        folders[child] = (folders[child] ?? 0) + 1;
      } else {
        files.add(_DocEntry(doc));
      }
    }
    final folderNames = folders.keys.toList()..sort();
    return <_Entry>[
      for (final name in folderNames) _FolderEntry(name, folders[name] ?? 0),
      ...files,
    ];
  }

  /// The grouped view: the chat's saved documents, then the container's
  /// files by what they are. A search keeps the groups and opens them.
  List<_Entry> _groupedEntries(String query) {
    bool hit(Map<String, dynamic> doc) =>
        query.isEmpty || labels.searchText(doc).contains(query);
    final bool all = options.scope == 'All';
    final saved = options.scope == 'Workspace'
        ? const <Map<String, dynamic>>[]
        : widget.documents.where((d) => d['kind'] != 'file' && hit(d)).toList();
    final List<Map<String, dynamic>> workspace = options.scope == 'Saved'
        ? const <Map<String, dynamic>>[]
        : widget.documents.where((d) => d['kind'] == 'file').toList();

    // Skills are folders: every file of one skill travels together.
    final skills = <String, List<Map<String, dynamic>>>{};
    final byGroup = <WorkspaceGroup, List<Map<String, dynamic>>>{
      for (final group in _kGroups) group: <Map<String, dynamic>>[],
    };
    for (final doc in workspace) {
      final WorkspaceGroup? group = labels.group(doc);
      if (group == null) continue;
      if (group == WorkspaceGroup.skills) {
        final String? folder = skillFolderOf('${doc['path']}');
        if (folder != null) skills.putIfAbsent(folder, () => []).add(doc);
      } else if (hit(doc)) {
        byGroup[group]?.add(doc);
      }
    }
    final skillRows = <_DocEntry>[];
    final skillChildren = <String, List<_DocEntry>>{};
    for (final MapEntry<String, List<Map<String, dynamic>>> skill
        in skills.entries) {
      final docs = skill.value;
      final main = docs.firstWhere(
        (d) => isSkillMain('${d['path']}'),
        orElse: () => docs.first,
      );
      final others = docs.where((d) => !identical(d, main)).toList()
        ..sort((a, b) => '${a['path']}'.compareTo('${b['path']}'));
      final bool mainHit = hit(main);
      final bool childHit = query.isNotEmpty && others.any(hit);
      if (!mainHit && !childHit) continue;
      final bool open = options.openSkills.contains(skill.key) || childHit;
      skillRows.add(
        _DocEntry(
          main,
          grouped: true,
          skillFolder: skill.key,
          childCount: others.length,
          open: open,
        ),
      );
      skillChildren[skill.key] = <_DocEntry>[
        for (final doc in others)
          if (!childHit || hit(doc))
            _DocEntry(doc, grouped: true, skillFolder: skill.key, child: true),
      ];
    }
    skillRows.sort(
      (a, b) => labels
          .title(a.doc)
          .toLowerCase()
          .compareTo(labels.title(b.doc).toLowerCase()),
    );
    byGroup[WorkspaceGroup.memory]?.sort(
      (a, b) =>
          '${a['path']}'.toLowerCase().compareTo('${b['path']}'.toLowerCase()),
    );

    final entries = <_Entry>[];
    if (all && saved.isNotEmpty) {
      entries.add(_SectionEntry('Saved in this chat', saved.length));
    }
    entries.addAll(saved.map((d) => _DocEntry(d)));
    final int fileCount =
        byGroup.values.fold<int>(0, (n, l) => n + l.length) +
        skillRows.fold<int>(0, (n, s) => n + 1 + s.childCount);
    if (fileCount == 0) return entries;
    if (all) {
      entries.add(_SectionEntry('${widget.owner}’s container', fileCount));
    }
    for (final group in _kGroups) {
      final int count = group == WorkspaceGroup.skills
          ? skillRows.length
          : byGroup[group]?.length ?? 0;
      if (count == 0) continue;
      final bool expanded =
          query.isNotEmpty || !options.collapsed.contains(group);
      entries.add(_GroupEntry(group, count, expanded: expanded));
      if (!expanded) continue;
      if (group == WorkspaceGroup.skills) {
        for (final row in skillRows) {
          entries.add(row);
          if (row.open) {
            entries.addAll(
              skillChildren[row.skillFolder] ?? const <_DocEntry>[],
            );
          }
        }
      } else {
        entries.addAll(
          (byGroup[group] ?? const <Map<String, dynamic>>[]).map(
            (d) => _DocEntry(d, grouped: true),
          ),
        );
      }
    }
    return entries;
  }

  @override
  Widget build(BuildContext context) {
    final query = options.query.trim().toLowerCase();
    final bool folderView = options.scope == 'Workspace' && query.isEmpty;
    final List<_Entry> entries = folderView
        ? _folderEntries()
        : _groupedEntries(query);
    // The grid shows tiles only: no headings, and a skill is one tile.
    final List<_Entry> tiles = entries
        .where((e) => e is _FolderEntry || (e is _DocEntry && !e.child))
        .toList();
    final bool empty = !entries.any((e) => e is _DocEntry || e is _FolderEntry);
    if (widget.phone) {
      return _buildPhone(context, entries, tiles, query, empty);
    }
    return _buildWide(context, entries, tiles, query, empty);
  }

  // --- the full-screen form --------------------------------------------------

  Widget _buildPhone(
    BuildContext context,
    List<_Entry> entries,
    List<_Entry> tiles,
    String query,
    bool empty,
  ) {
    final double bottom = MediaQuery.paddingOf(context).bottom;
    final bool crumbs = options.scope == 'Workspace' && query.isEmpty;
    return CustomScrollView(
      slivers: <Widget>[
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, widget.topInset, 16, 4),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (widget.banner case final Widget banner) ...<Widget>[
                  banner,
                  const SizedBox(height: 12),
                ],
                _SearchField(
                  controller: _search,
                  onChanged: (String value) =>
                      setState(() => options.query = value),
                  onClear: () => setState(() {
                    _search.clear();
                    options.query = '';
                  }),
                ),
                const SizedBox(height: 10),
                ConnectedGroup(
                  labels: _kScopeLabels,
                  selected: _kScopes.indexOf(options.scope),
                  margin: EdgeInsets.zero,
                  onSelected: (int i) => _setScope(_kScopes[i]),
                ),
                if (crumbs) _buildCrumbs(context),
                const SizedBox(height: 6),
              ],
            ),
          ),
        ),
        if (empty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _EmptyBlock(
              icon: query.isEmpty ? HugeIcons.folder01 : HugeIcons.search01,
              title: query.isEmpty ? 'No files here' : 'No matching files',
              detail: query.isEmpty
                  ? 'This view contains no catalogued files.'
                  : 'Try another name or path.',
            ),
          )
        else if (options.grid)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, bottom + 24),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                mainAxisExtent:
                    150 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 2),
              ),
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int index) => _gridItem(tiles[index]),
                childCount: tiles.length,
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(6, 0, 6, bottom + 24),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (BuildContext context, int index) => _listItem(entries, index),
                childCount: entries.length,
              ),
            ),
          ),
      ],
    );
  }

  /// Where in the container's tree the list is standing. The root crumb is the
  /// workspace itself; every other one is a folder that really exists in the
  /// catalog.
  Widget _buildCrumbs(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            _Crumb(
              key: const ValueKey<String>('files_crumb_root'),
              label: 'Workspace',
              icon: HugeIcons.folder01,
              onTap: () => setState(() => options.folder = []),
            ),
            for (int i = 0; i < options.folder.length; i++) ...<Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: HugeIcon(
                  HugeIcons.arrowRight01,
                  size: 14,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              _Crumb(
                key: ValueKey<String>('files_crumb_$i'),
                label: options.folder[i],
                onTap: () => setState(
                  () => options.folder = options.folder.take(i + 1).toList(),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // --- the dialog form -------------------------------------------------------

  Widget _buildWide(
    BuildContext context,
    List<_Entry> entries,
    List<_Entry> tiles,
    String query,
    bool empty,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _search,
                  onChanged: (value) => setState(() => options.query = value),
                  decoration: InputDecoration(
                    hintText: 'Search files',
                    prefixIcon: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: HugeIcon(HugeIcons.search01, size: 20),
                    ),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    suffixIcon: query.isEmpty
                        ? null
                        : Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ExpressiveIconButton(
                              hugeIcon: HugeIcons.cancel01,
                              tooltip: 'Clear search',
                              size: 36,
                              onTap: () => setState(() {
                                _search.clear();
                                options.query = '';
                              }),
                            ),
                          ),
                    suffixIconConstraints: const BoxConstraints(
                      minWidth: 44,
                      minHeight: 44,
                    ),
                    filled: true,
                    fillColor: scheme.surfaceContainerHighest,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        ConnectedGroup.outerRadius,
                      ),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ExpressiveIconButton(
                hugeIcon: options.grid
                    ? HugeIcons.listView
                    : HugeIcons.gridView,
                tooltip: options.grid ? 'List view' : 'Grid view',
                onTap: () => setState(() => options.grid = !options.grid),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (final scope in _kScopes)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(scope),
                    selected: options.scope == scope,
                    onSelected: (_) => _setScope(scope),
                  ),
                ),
            ],
          ),
        ),
        if (options.scope == 'Workspace' && query.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  _Crumb(
                    label: 'Workspace',
                    icon: HugeIcons.folder01,
                    onTap: () => setState(() => options.folder = []),
                  ),
                  for (var i = 0; i < options.folder.length; i++) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: HugeIcon(HugeIcons.arrowRight01, size: 14),
                    ),
                    _Crumb(
                      label: options.folder[i],
                      onTap: () => setState(
                        () => options.folder = options.folder
                            .take(i + 1)
                            .toList(),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        Expanded(
          child: empty
              ? _EmptyBlock(
                  icon: query.isEmpty ? HugeIcons.folder01 : HugeIcons.search01,
                  title: query.isEmpty ? 'No files here' : 'No matching files',
                  detail: query.isEmpty
                      ? 'This view contains no catalogued files.'
                      : 'Try another name or path.',
                )
              : options.grid
              ? LayoutBuilder(
                  builder: (context, constraints) => GridView.builder(
                    padding: const EdgeInsets.all(16),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: constraints.maxWidth >= 520 ? 3 : 2,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      mainAxisExtent:
                          150 *
                          MediaQuery.textScalerOf(context).scale(1).clamp(1, 2),
                    ),
                    itemCount: tiles.length,
                    itemBuilder: (context, index) => _gridItem(tiles[index]),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
                  itemCount: entries.length,
                  itemBuilder: (context, index) => _listItem(entries, index),
                ),
        ),
      ],
    );
  }

  // --- the rows themselves, shared by both forms -----------------------------

  Widget _listItem(List<_Entry> entries, int index) {
    final _Entry entry = entries[index];
    switch (entry) {
      case _SectionEntry(:final title, :final count):
        return _GroupHeading(
          title: title,
          count: count,
          topInset: index == 0 ? 4 : 20,
        );
      case _GroupEntry(:final group, :final count, :final expanded):
        return _FoldHeading(
          key: ValueKey<String>('files_group_${group.name}'),
          title: _groupTitle(group),
          count: count,
          expanded: expanded,
          onTap: options.query.trim().isNotEmpty
              ? null
              : () => setState(() {
                  if (!options.collapsed.remove(group)) {
                    options.collapsed.add(group);
                  }
                }),
        );
      case _FolderEntry(:final name, :final count):
        return Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: _folder(name, count),
        );
      case _DocEntry():
        return Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: _docRow(entry),
        );
    }
  }

  Widget _docRow(_DocEntry entry) {
    final doc = entry.doc;
    final bool selected = widget.selectedId == doc['id'];
    final String? folder = entry.skillFolder;
    return _DocumentRow(
      key: ValueKey<String>('files_row_${doc['id']}'),
      title: entry.child ? '${doc['title'] ?? doc['path']}' : labels.title(doc),
      detail: labels.detail(doc, grouped: entry.grouped),
      tooltip: labels.tooltip(doc),
      tile: labels.tile(doc, selected: selected),
      selected: selected,
      indent: entry.child,
      onTap: () => widget.onSelect(doc),
      // While a search runs, a skill with a matching file stays open, so the
      // fold target would do nothing: it is not drawn.
      trailing:
          entry.childCount == 0 ||
              folder == null ||
              options.query.trim().isNotEmpty
          ? null
          : ExpressiveIconButton(
              key: ValueKey<String>('files_skill_toggle_$folder'),
              hugeIcon: entry.open
                  ? HugeIcons.arrowUp01
                  : HugeIcons.arrowDown01,
              size: 40,
              color: Colors.transparent,
              tooltip: entry.open
                  ? 'Hide the skill’s files'
                  : 'Show the skill’s ${entry.childCount + 1} files',
              onTap: () => setState(() {
                if (!options.openSkills.remove(folder)) {
                  options.openSkills.add(folder);
                }
              }),
            ),
    );
  }

  Widget _gridItem(_Entry entry) => switch (entry) {
    _FolderEntry(:final name, :final count) => _folder(name, count, grid: true),
    _DocEntry(:final doc) => _FileGridTile(
      title: labels.title(doc),
      detail: _sizeLabel(doc) ?? _kindLabel(doc),
      tooltip: labels.tooltip(doc),
      tile: labels.tile(doc),
      onTap: () => widget.onSelect(doc),
    ),
    _ => const SizedBox.shrink(),
  };

  /// The skill a folder of the folder view is, when it is one: browsing
  /// `skills/` shows names, not slugs.
  Map<String, dynamic>? _skillMainIn(String name) {
    final String folder = <String>[...options.folder, name].join('/');
    if (skillFolderOf('$folder/SKILL.md') != folder) return null;
    for (final doc in widget.documents) {
      final Object? path = doc['path'];
      if (path is String &&
          isSkillMain(path) &&
          skillFolderOf(path) == folder) {
        return doc;
      }
    }
    return null;
  }

  Widget _folder(String name, int count, {bool grid = false}) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final Map<String, dynamic>? skill = _skillMainIn(name);
    final String label = skill == null ? name : labels.skillTitle(skill);
    final String countLabel = '$count ${count == 1 ? 'file' : 'files'}';
    final String? description = skill == null
        ? null
        : labels.skillInfo?.call(skill)?.description;
    final String detail = description == null
        ? countLabel
        : '$countLabel · $description';
    final Widget tile = skill != null
        ? const _KindTile(kind: FileKind.code, glyph: HugeIcons.puzzle)
        : Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(48 * 0.34),
            ),
            child: HugeIcon(
              HugeIcons.folder03,
              size: 22,
              color: scheme.onSurfaceVariant,
            ),
          );
    return MorphTap(
      onTap: () => setState(() => options.folder = [...options.folder, name]),
      color: grid ? scheme.surfaceContainerHigh : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: grid ? kBorderRadiusCard : kBorderRadiusRow,
      ),
      padding: grid
          ? const EdgeInsets.all(14)
          : const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: grid
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                tile,
                const Spacer(),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  countLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            )
          : Row(
              children: [
                tile,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                HugeIcon(
                  HugeIcons.arrowRight01,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
    );
  }
}

/// One step of the workspace path. It is a target, so it is the app's own
/// target: a springing capsule, never a Material text button.
class _Crumb extends StatelessWidget {
  const _Crumb({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
  });

  final String label;
  final HugeIconData? icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return MorphTap(
      onTap: onTap,
      color: scheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon case final HugeIconData glyph) ...<Widget>[
            HugeIcon(glyph, size: 16, color: scheme.onSurfaceVariant),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// The list's search input, in the shape the roster uses: one rounded filled
/// field, the app's own glyph inside it, and a clear target that appears only
/// when there is something to clear.
class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool hasText = controller.text.isNotEmpty;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(ConnectedGroup.outerRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 5, 7, 5),
        child: Row(
          children: <Widget>[
            HugeIcon(
              HugeIcons.search01,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                textInputAction: TextInputAction.search,
                cursorColor: scheme.primary,
                style: theme.textTheme.titleMedium,
                decoration: InputDecoration(
                  isCollapsed: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  hintText: 'Search files',
                  hintStyle: theme.textTheme.titleMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                ),
              ),
            ),
            hasText
                ? ExpressiveIconButton(
                    hugeIcon: HugeIcons.cancel01,
                    onTap: onClear,
                    size: 40,
                    color: scheme.surfaceContainerHigh,
                    tooltip: 'Clear search',
                  )
                : const SizedBox(width: 8, height: 40),
          ],
        ),
      ),
    );
  }
}

class _FileGridTile extends StatelessWidget {
  const _FileGridTile({
    required this.title,
    required this.detail,
    required this.tooltip,
    required this.tile,
    required this.onTap,
  });
  final String title;
  final String detail;
  final String tooltip;
  final Widget tile;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return MorphTap(
      onTap: onTap,
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: kBorderRadiusCard),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          tile,
          const Spacer(),
          Tooltip(
            message: tooltip,
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
