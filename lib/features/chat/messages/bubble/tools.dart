// lib/features/chat/messages/bubble/tools.dart
//
// Part of message_bubble.dart — the tool-call side of a turn: the reasoning
// card + model footer, the activity timeline bar, the tap-through tool-detail
// sheet, the inline artifact cards, and the ask_user option buttons.

// ignore_for_file: invalid_use_of_protected_member

part of '../message_bubble.dart';

extension _MessageBubbleTools on _MessageBubbleState {
  /// Renders a reasoning content block as an expandable card. Renders
  /// NO external margin — callers control the gap below the card via
  /// SizedBox (typically `_kCardStackGap` or `_kBlockGap`).
  Widget _buildBlockReasoning(
    String text,
    Color accentColor, {
    bool live = false,
    bool carriesTurnStatus = false,
  }) {
    // The same timeline the tool rounds use — one thinking step on the
    // rail, opened by a tap. There is no second design for reasoning.
    //
    // A reasoning round that is the turn's last one also carries the turn's
    // clock and its model line, exactly like the tool rounds do: without it
    // the interleaved layout showed a bare "Thought" with no time at all.
    final bool isRunning = widget.isStreamingMessage && live;
    return AgentActivityTimeline(
      foldKey: _foldKey(
        'reasoning:${carriesTurnStatus ? 'turn' : 'step'}:'
        '${_foldTextSlot(text)}',
      ),
      toolCalls: const <ToolCall>[],
      steps: <AgentActivityStep>[AgentActivityStep.reasoning(text)],
      isRunning: isRunning,
      phase: _currentPhase(isRunning),
      startedAt: carriesTurnStatus && isRunning ? widget.turnStartedAt : null,
      finalDuration: carriesTurnStatus && !isRunning ? widget.workedFor : null,
      footer: carriesTurnStatus && _hasModelInfo ? _buildMetaFooter() : null,
      liveVerb: carriesTurnStatus ? _agentsLive?.verb : null,
      liveTrailing: carriesTurnStatus ? _agentsLive?.trailing : null,
      liveListenable: carriesTurnStatus ? _agentsLive?.listenable : null,
    );
  }

  /// The turn's status with no step to hang it on: the header alone, while
  /// the request is still travelling or the server is reading the prompt and
  /// there is nothing else on screen yet.
  Widget _buildTurnStatusOnly() {
    // A settled turn with no step to show is the quiet meta line — how long
    // it took, and the model when the reader asked for it. Only a running
    // turn needs the counting header.
    if (!widget.isStreamingMessage) return _buildMetaFooter();
    if (_agentsLive != null) return _buildAgentsLivePanel();
    return AgentActivityTimeline(
      toolCalls: const <ToolCall>[],
      steps: const <AgentActivityStep>[],
      isRunning: true,
      phase: _currentPhase(true),
      startedAt: widget.turnStartedAt,
      footer: _hasModelInfo ? _buildMetaFooter() : null,
      liveVerb: _agentsLive?.verb,
      liveTrailing: _agentsLive?.trailing,
      liveListenable: _agentsLive?.listenable,
    );
  }

  /// Unified status bar for reasoning and model info, matching function_calling
  /// client design: expandable cards with accent-tinted backgrounds.
  ///
  /// Renders NO external margin — callers control the gap below the bar
  /// via SizedBox using the `_kBlockGap` constant.
  Widget _buildInfoStatusBar(Color iconFgColor, Color accentColor) {
    final bool isStreaming = widget.isReasoningStreaming;
    final String reasoning = _hasReasoning ? (widget.reasoning ?? '') : '';

    // No reasoning happened and nothing is streaming: never claim "Thought".
    // A model that just answered (e.g. "Hi") produced no reasoning tokens, so
    // the collapsible "Thought for X" bar would open onto nothing. Show only
    // the quiet model footer when there is one, and otherwise render nothing.
    if (!isStreaming && reasoning.trim().isEmpty) {
      return _buildMetaFooter();
    }

    return AgentActivityTimeline(
      foldKey: _foldKey('info'),
      toolCalls: const <ToolCall>[],
      steps: <AgentActivityStep>[
        if (reasoning.trim().isNotEmpty) AgentActivityStep.reasoning(reasoning),
      ],
      isRunning: isStreaming,
      // A turn with no tool call runs through here, so it needs the same
      // header the tool path gets: the live phase and a count from the
      // request, then the settled duration once the answer is there.
      phase: _currentPhase(isStreaming),
      startedAt: isStreaming ? widget.turnStartedAt : null,
      finalDuration: isStreaming ? null : widget.workedFor,
      footer: _hasModelInfo ? _buildMetaFooter() : null,
      liveVerb: _agentsLive?.verb,
      liveTrailing: _agentsLive?.trailing,
      liveListenable: _agentsLive?.listenable,
    );
  }

  /// The phase of the running stream, taken straight from the stream rather
  /// than guessed from what has arrived so far: "no text yet" cannot tell a
  /// request still in flight from a server reading a long prompt, and those
  /// two waits fail for different reasons. Null when this message is not the
  /// one currently running.
  StreamPhase? _currentPhase(bool isRunning) {
    if (!isRunning) return null;
    // The chat this bubble belongs to, passed down by the list. The old code
    // read `ArtifactStorageService.activeChatId`, which only the mobile root
    // wrapper ever sets — on desktop the lookup always missed, so the header
    // never said anything but "Thinking".
    final chatId = widget.chatId ?? ArtifactStorageService.activeChatId;
    if (chatId == null || chatId.isEmpty) return null;
    return StreamingManager().phaseOf(chatId);
  }

  /// An Agents thread's live status — the phase the agent's run is in,
  /// read from the host's frames (`agents_live_status.dart`). Null in a plain
  /// chat, and for a message that is not the one running.
  AgentsLiveStatus? get _agentsLive {
    if (!widget.isStreamingMessage) return null;
    return AgentsLiveStatus.forChat(
      widget.chatId ?? ArtifactStorageService.activeChatId,
      turnStartedAt: widget.turnStartedAt,
    );
  }

  /// The running Agents turn: three typing dots and nothing else, until the
  /// reader taps them. Then the panel says what the agent is doing — the
  /// phase and the clock, the thinking, every call with its arguments and a
  /// one-line result — read live from the run ledger, because the host
  /// reports its steps there and the message only receives them once the
  /// run is over. It ignores the quiet "Show activity" / "Show thinking"
  /// switches: opening the panel is the request to see the work.
  ///
  /// Once the turn settles the bubble draws its usual folded rounds
  /// ("Worked for 13s") again.
  Widget _buildAgentsLivePanel() {
    final AgentsLiveStatus live = _agentsLive!;
    List<AgentActivityStep> steps() => live.steps(
      fallbackReasoning: _agentsFallbackReasoning(),
      fallbackCalls: _collectAllToolCalls(),
    );
    return Column(
      key: const ValueKey<String>('agents-live-column'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // Rows nobody typed (a loaded skill, the plan rules) show as chips
        // the moment the host writes them, not only after the replay.
        ListenableBuilder(
          listenable: live.listenable,
          builder: (BuildContext context, _) {
            final rows = live
                .contextRows()
                // The machinery (a skill list, a loaded skill) only in the
                // debug view, as on every other row (CHAT-287).
                .where((row) => agentsShowsContextRow(row.source))
                .toList();
            if (rows.isEmpty) return const SizedBox.shrink();
            return Column(
              key: const ValueKey<String>('agents-live-context'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final row in rows)
                  AgentsContextChip(source: row.source, text: row.text),
              ],
            );
          },
        ),
        _buildAgentsLiveTimeline(live, steps),
        // An approval answered during the run stays in view as its row,
        // read from the same live source as the panel.
        ListenableBuilder(
          listenable: live.listenable,
          builder: (BuildContext context, _) {
            final List<Widget> rows = _buildApprovalRows(<ToolCall>[
              for (final AgentActivityStep step in steps())
                if (step.toolCall != null) step.toolCall!,
            ]);
            if (rows.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: _kArtifactGap),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: rows,
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildAgentsLiveTimeline(
    AgentsLiveStatus live,
    List<AgentActivityStep> Function() steps,
  ) {
    return AgentActivityTimeline(
      key: const ValueKey<String>('agents-live-panel'),
      foldKey: _foldKey('live'),
      toolCalls: const <ToolCall>[],
      isRunning: true,
      liveDots: true,
      showResultSummaries: true,
      liveSteps: steps,
      phase: _currentPhase(true),
      startedAt: widget.turnStartedAt,
      liveVerb: live.verb,
      liveTrailing: live.trailing,
      liveNote: live.note,
      liveListenable: live.listenable,
      onStepTap: _showToolCallDetails,
      onSourceTap: _openSourceUrl,
    );
  }

  /// The answered approvals among [calls], each as its transcript row
  /// (`AgentsApprovalRow`): "Approved: …" with Undo for a lasting answer.
  /// Only in an Agents thread; one row per approval id.
  List<Widget> _buildApprovalRows(Iterable<ToolCall> calls) {
    final String? chatId = widget.chatId ?? ArtifactStorageService.activeChatId;
    if (chatId == null || !ChatOrigin.isAgentsThread(chatId)) {
      return const <Widget>[];
    }
    final List<Widget> rows = <Widget>[];
    final Set<String> seen = <String>{};
    final Set<String> reconnects = <String>{};
    for (final ToolCall call in calls) {
      // A connector whose sign-in lapsed (CHAT-77): one reconnect card per
      // connector, drawn from the host's structured `auth_required`.
      final AgentsAuthRequired? auth = AgentsAuthRequired.fromToolCall(call);
      if (auth != null) {
        if (reconnects.add(auth.dedupeKey)) {
          rows.add(
            Padding(
              padding: EdgeInsets.only(top: rows.isEmpty ? 0 : _kArtifactGap),
              child: AgentsReconnectCard(auth: auth, threadKey: chatId),
            ),
          );
        }
        continue;
      }
      if (call.name != 'ask_user') continue;
      final AgentsApprovalGrant? grant = AgentsApprovalGrant.fromArguments(
        call.arguments,
      );
      if (grant == null || !seen.add(grant.approvalId)) continue;
      rows.add(
        Padding(
          padding: EdgeInsets.only(top: rows.isEmpty ? 0 : _kArtifactGap),
          child: AgentsApprovalRow(
            key: ValueKey<String>('approval-${grant.approvalId}'),
            grant: grant,
            threadKey: chatId,
          ),
        ),
      );
    }
    return rows;
  }

  /// The thinking the message itself holds, for a run the ledger does not
  /// know (yet): the reasoning blocks in order, else the flat field.
  String _agentsFallbackReasoning() {
    final blocks = widget.contentBlocks;
    if (blocks != null) {
      final String joined = blocks
          .where((b) => b.type == ContentBlockType.reasoning)
          .map((b) => b.text?.trim() ?? '')
          .where((t) => t.isNotEmpty)
          .join('\n\n');
      if (joined.isNotEmpty) return joined;
    }
    return widget.reasoning ?? '';
  }

  /// The quiet line under an answer.
  ///
  /// How long the answer took, and nothing else by default. Which model
  /// answered and on which provider is not what anyone is reading an answer
  /// for; it appears only when the reader has asked for it in settings, and
  /// the tokens-per-second the same way.
  /// What the quiet meta line says: the time the turn took, and the model,
  /// provider and speed when the reader asked for them. Empty means no line.
  List<String> _metaFooterParts() {
    final Duration? known = widget.workedFor;
    // A zero length is not a measurement (CHAT-288, "Worked for 0.0s").
    final Duration? worked = known != null && isMeasuredTurnLength(known)
        ? known
        : null;
    // How long the answer took is always printed when it is known, including
    // a turn that took under a second: the reader asked for the time, not for
    // the time when it happens to be round.
    return <String>[
      if (worked != null) formatAgentDuration(worked),
      if (_hasModelInfo) widget.modelLabel ?? '',
      if (_hasModelInfo && (widget.modelProvider?.isNotEmpty ?? false))
        widget.modelProvider!,
      if (_shouldShowTps) '${widget.tps!.toStringAsFixed(1)} tok/s',
      // Token usage rides with the model line: both are for a reader who
      // asked to see what the answer cost (the "Show model info" switch).
      if (_hasModelInfo) ?_usageFooterPart(),
    ].where((part) => part.trim().isNotEmpty).toList();
  }

  /// "1.2k in · 340 out · 1.0k cached" for the meta line, or null when the
  /// reply's usage is unknown. An unknown cache count is left out, never 0.
  String? _usageFooterPart() {
    final TurnUsage? usage = widget.usage;
    if (usage == null) return null;
    final AppLocalizations? l10n = AppLocalizations.of(context);
    String t(String key, String english, int n) {
      final String? text = l10n?.toolActivityText(key);
      final String pattern = text == null || text.startsWith('toolActivity_')
          ? english
          : text;
      return pattern.replaceAll('{n}', compactTokenCount(n));
    }

    final List<String> parts = <String>[
      if (usage.promptTokens != null)
        t('tokensIn', '{n} in', usage.promptTokens!),
      if (usage.completionTokens != null)
        t('tokensOut', '{n} out', usage.completionTokens!),
      if (usage.cachedTokens != null)
        t('tokensCached', '{n} cached', usage.cachedTokens!),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Widget _buildMetaFooter() {
    final theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    final bool hasDuration = widget.workedFor != null;
    final List<String> parts = _metaFooterParts();

    if (parts.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Row(
        children: [
          AppIcon(
            hasDuration ? Icons.schedule_rounded : Icons.smart_toy_outlined,
            size: 13,
            color: muted,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              parts.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          ),
        ],
      ),
    );
  }

  /// Renders inline artifact cards for artifact_manager tool calls, so users
  /// can re-open the artifact panel after closing it (Claude.ai style).
  ///
  /// Cards render NO external padding — callers must stack them through
  /// `_stackArtifactCards` (or insert `_kArtifactGap` spacers manually)
  /// so the artifact-to-artifact spacing lives in the layout, not in
  /// this builder. Previously every card was wrapped in
  /// `Padding(bottom: 6)`, which silently added a 6 px tail after the
  /// last card on top of whatever spacer the caller appended.
  Map<String, Widget> _artifactCardsByCall(Iterable<ToolCall> toolCalls) {
    // Office documents of this message: one "In Office öffnen" card each,
    // under the document's last tool call (docs/OFFICE.md).
    final Map<String, Widget> officeCards = kFeatureOffice
        ? <String, Widget>{
            for (final card in officeToolCards([
              for (final tc in toolCalls)
                if (tc.status == ToolCallStatus.completed)
                  (
                    id: tc.id,
                    name: tc.name,
                    args: tc.arguments,
                    result: tc.result,
                  ),
            ]))
              card.callId: OfficeToolCard(data: card, chatId: widget.chatId),
          }
        : const <String, Widget>{};
    if (!kFeatureArtifacts) return officeCards;

    // One card per artifact_id, not one per tool call. A single document is
    // often compiled several times in one turn (a failed compile, a retry, a
    // layout-tightening pass), and every successful call used to spawn its own
    // identical card — the user saw the same PDF stacked three or four times.
    // Dedupe by artifact_id: keep the LAST successful call for each id, so the
    // card shows the final version with no stale "(was vN)" hint, while a
    // genuinely different document (a new id) still gets its own card.
    //
    // Insertion order is first-seen; reassigning an existing key keeps that
    // position and swaps in the latest card. Error chips are collected
    // separately and only shown for ids that never produced a real artifact.
    final artifactCards = <String, MapEntry<String, Widget>>{};
    final errorCards = <String, MapEntry<String, Widget>>{};
    final anonErrorCards = <String, Widget>{};

    for (final tc in toolCalls) {
      if (tc.name != 'artifact_manager' && tc.name != 'typst_compile') {
        continue;
      }

      // Render error ToolCalls as a visible error chip so silent failures
      // (malformed tag, RLS denial, network error) surface to the user
      // instead of producing a mysteriously empty chat bubble.
      if (tc.status == ToolCallStatus.error) {
        final rawId = tc.arguments['artifact_id'];
        final id = rawId is String ? rawId.trim() : '';
        final card = _ArtifactErrorCard(call: tc);
        if (id.isEmpty) {
          anonErrorCards[tc.id] = card;
        } else {
          errorCards[id] = MapEntry(tc.id, card);
        }
        continue;
      }
      if (tc.status != ToolCallStatus.completed) continue;

      String artifactId = '';
      String title = '';
      String type = '';

      if (tc.name == 'artifact_manager') {
        final args = tc.arguments;
        final action = args['action'] as String? ?? '';
        if (action != 'create' && action != 'rewrite') continue;
        artifactId = args['artifact_id'] as String? ?? '';
        if (artifactId.isEmpty) continue;
        title = args['title'] as String? ?? artifactId;
        type = args['type'] as String? ?? '';
      } else {
        // typst_compile
        final args = tc.arguments;
        artifactId = args['artifact_id'] as String? ?? '';
        if (artifactId.isEmpty) continue;
        final rawTitle = args['title'];
        title = (rawTitle is String && rawTitle.trim().isNotEmpty)
            ? rawTitle.trim()
            : artifactId;
        type = 'typst';
      }

      // Parse "version: N" from the tool result so each chip can open the
      // exact snapshot that was produced at this point in the chat.
      int? version;
      final result = tc.result;
      if (result != null) {
        final match = RegExp(r'version:\s*(\d+)').firstMatch(result);
        if (match != null) {
          version = int.tryParse(match.group(1) ?? '');
        }
      }

      // A typst_compile that failed to compile is status=completed but saved
      // nothing (its result carries the compiler error, no "version:"). Do not
      // render a phantom card for it — only a call that actually stored an
      // artifact should show one.
      if (tc.name == 'typst_compile' && version == null) continue;

      artifactCards[artifactId] = MapEntry(
        tc.id,
        _ArtifactInlineCard(
          artifactId: artifactId,
          title: title,
          type: type,
          authoredVersion: version,
        ),
      );
    }

    return Map.fromEntries([
      ...artifactCards.values,
      // Only surface an error chip for an id that never produced a real
      // artifact this turn — a later successful compile makes the earlier
      // failure noise.
      for (final entry in errorCards.entries)
        if (!artifactCards.containsKey(entry.key)) entry.value,
      ...anonErrorCards.entries,
      ...officeCards.entries,
    ]);
  }

  /// Wrap a list of artifact cards into one cohesive "artifact stack":
  /// a `_kArtifactGap` after every card, including the last one, so the
  /// stack reads as a single visual unit attached to the tool-call bar
  /// above it. Callers add a separate `_kBlockGap` AFTER the stack to
  /// separate it from the next block in the message body. Matches the
  /// legacy baked-in `Padding(bottom: 6)` per-card behaviour for visual
  /// parity with master HEAD.
  List<Widget> _stackArtifactCards(List<Widget> cards) {
    if (cards.isEmpty) return cards;
    final out = <Widget>[];
    for (final card in cards) {
      out.add(card);
      out.add(const SizedBox(height: _kArtifactGap));
    }
    return out;
  }

  /// Returns a self-contained tool-calls bar (the pill with the
  /// "Tools…" header + the expandable list of call cards). Renders NO
  /// external margin — callers must wrap with `SizedBox(height:
  /// _kBlockGap)` (and `_kArtifactGap` for any attached artifact stack)
  /// for spacing relative to sibling blocks. Re-adding a hidden margin
  /// here was the bug fixed in commit b8e4414.
  /// The round's work as a plain timeline: every step while it runs, one
  /// folded line ("Worked for 13s") once the answer is there.
  ///
  /// Tapping a step opens its arguments and result in a sheet — the raw
  /// data the old expandable bar showed inline, without the box competing
  /// with the answer for attention.
  Widget _buildActivityTimeline(
    List<ToolCall> toolCalls, {
    List<_ToolTimelineEntry>? contentBlockTimeline,
    bool live = false,
    bool carriesTurnStatus = true,
  }) {
    // The live round keeps counting while the message streams — including
    // the stretch after its last tool, where the model is writing and the
    // counter used to sit frozen at the time the tools took.
    final bool isRunning =
        widget.isStreamingMessage &&
        (live ||
            toolCalls.any(
              (t) =>
                  t.status == ToolCallStatus.running ||
                  t.status == ToolCallStatus.pending,
            ));

    // The Agents "Show thinking" switch: off keeps the tool steps and drops
    // the reasoning, which the host sends as content blocks. It holds in
    // every Agents thread, the desktop one too (it showed "Thought for"
    // there with the switch off, 2026-12-05).
    final hideReasoning = _hidesAgentsReasoning;
    final steps = hideReasoning
        ? <AgentActivityStep>[
            for (final call in toolCalls) AgentActivityStep.tool(call),
          ]
        : contentBlockTimeline == null
        ? null
        : <AgentActivityStep>[
            for (final entry in contentBlockTimeline)
              if (entry.isReasoning)
                AgentActivityStep.reasoning(entry.reasoning!)
              else if (entry.toolCall != null)
                AgentActivityStep.tool(entry.toolCall!),
          ];

    return AgentActivityTimeline(
      foldKey: _foldKey(
        toolCalls.isEmpty ? 'tools' : 'tools:${toolCalls.first.id}',
      ),
      toolCalls: toolCalls,
      steps: steps,
      isRunning: isRunning,
      phase: _currentPhase(isRunning),
      // Only ONE round per message carries the turn's own clock and its
      // model line. An earlier round falls back to its own tool stamps, so
      // a message with three rounds does not print the whole turn's length
      // three times over.
      startedAt: carriesTurnStatus && isRunning ? widget.turnStartedAt : null,
      finalDuration: carriesTurnStatus && !isRunning ? widget.workedFor : null,
      footer: carriesTurnStatus && _hasModelInfo ? _buildMetaFooter() : null,
      liveVerb: carriesTurnStatus ? _agentsLive?.verb : null,
      liveTrailing: carriesTurnStatus ? _agentsLive?.trailing : null,
      liveListenable: carriesTurnStatus ? _agentsLive?.listenable : null,
      onStepTap: _showToolCallDetails,
      onSourceTap: _openSourceUrl,
    );
  }

  /// The [AgentActivityTimeline.foldKey] of the block in [slot] of this
  /// message, or null when the message has no id (then the block keeps its
  /// state itself, as before).
  String? _foldKey(String slot) {
    final String? id = widget.messageId;
    return id == null || id.isEmpty ? null : '$id:$slot';
  }

  /// A slot for a reasoning block that does not move while its text grows:
  /// the hash of its first 48 characters (a block with less than that is
  /// still streaming and folds when the turn ends anyway).
  static String _foldTextSlot(String text) =>
      text.length < 48 ? 'short' : text.substring(0, 48).hashCode.toString();

  /// Open a source chip's page in the browser.
  Future<void> _openSourceUrl(AgentActivitySource source) async {
    final uri = Uri.tryParse(source.url);
    if (uri == null) return;
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
    } catch (_) {
      // Nothing to do when the device has no handler for it.
    }
  }

  void _showToolCallDetails(ToolCall toolCall) {
    final theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: theme.colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * 0.75,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    toolCall.name,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 10),
                  _buildToolCallExpandedWidget(toolCall),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildToolCallExpandedWidget(ToolCall toolCall) {
    final sections = <Widget>[];

    final args = Map<String, dynamic>.from(toolCall.arguments);
    final rawCode = args.remove('code');
    final String? codeArg = rawCode is String && rawCode.isNotEmpty
        ? rawCode
        : null;

    // For notes updates that render a diff, the diff card already shows
    // exactly what changed — so suppress the redundant raw args
    // (action / edits / content) to avoid showing the same change twice.
    final bool hasDiffResult =
        toolCall.result != null && _diffBlockRegex.hasMatch(toolCall.result!);
    final bool suppressArgs = toolCall.name == 'notes' && hasDiffResult;
    // A shell result draws as a terminal that prints its own command line,
    // so the command is not repeated as an argument above it.
    final bool terminal = _isTerminalCall(toolCall);
    if (terminal) {
      args.remove('command');
      args.remove('cmd');
      args.remove('exit_code');
    }

    if (codeArg != null) {
      sections.add(_buildToolSection(label: 'code', body: codeArg, mono: true));
    }

    if (!suppressArgs) {
      args.forEach((k, v) {
        if (v == null) return;
        if (v is String) {
          final mono = v.contains('\n') || v.length > 80;
          sections.add(_buildToolSection(label: k, body: v, mono: mono));
        } else if (v is num || v is bool) {
          sections.add(_buildToolSection(label: k, body: v.toString()));
        } else {
          String pretty;
          try {
            pretty = const JsonEncoder.withIndent('  ').convert(v);
          } catch (_) {
            pretty = v.toString();
          }
          sections.add(_buildToolSection(label: k, body: pretty, mono: true));
        }
      });
    }

    final result = toolCall.result;
    if (result != null && result.isNotEmpty) {
      sections.addAll(_buildToolResultSections(toolCall, result));
    } else if (toolCall.status == ToolCallStatus.running ||
        toolCall.status == ToolCallStatus.pending) {
      sections.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            'Running…',
            style: TextStyle(
              fontSize: 12,
              fontStyle: FontStyle.italic,
              color: Theme.of(context).colorScheme.onSurface
                  .withValues(alpha: 0.6),
            ),
          ),
        ),
      );
    }

    if (sections.isEmpty) {
      return Text(
        'No details.',
        style: TextStyle(
          fontSize: 12,
          fontStyle: FontStyle.italic,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: sections,
    );
  }

  Widget _buildToolSection({
    required String label,
    required String body,
    bool mono = false,
  }) {
    // ignore: parameter_assignments — the body is reshaped once, in place,
    // when it turns out to be JSON.
    final colorScheme = Theme.of(context).colorScheme;
    final labelColor = colorScheme.onSurface.withValues(alpha: 0.7);
    final bodyColor = colorScheme.onSurface.withValues(alpha: 0.85);

    // Same rule as _buildExpandableCard: with a shared SelectionArea the body
    // is plain Text so it belongs to the one selection of the message list.
    Widget bodyText(TextStyle style) => widget.useSharedSelectionArea
        ? Text(body, style: style)
        : SelectableText(body, style: style);

    // A tool body is rarely prose: JSON arrives as one unbroken line, and a
    // brief arrives as markdown with its asterisks showing. Both are worth
    // recognising before falling back to monospace text.
    final classified = classifyToolBody(body);
    if (classified.kind == ToolBodyKind.markdown) {
      return _buildToolSectionFrame(
        label: label,
        labelColor: labelColor,
        child: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: MarkdownMessage(
            text: classified.text,
            textColor: bodyColor,
            backgroundColor: colorScheme.surface,
            wrapWithSelectionArea: !widget.useSharedSelectionArea,
            paragraphFontSize: 12,
          ),
        ),
      );
    }
    if (classified.kind == ToolBodyKind.json) {
      body = classified.text;
      mono = true;
    }

    final Widget bodyWidget = mono
        ? Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: colorScheme.onSurface.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: colorScheme.onSurface.withValues(alpha: 0.08),
              ),
            ),
            child: bodyText(
              TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                height: 1.4,
                color: bodyColor,
              ),
            ),
          )
        : Padding(
            padding: const EdgeInsets.only(top: 2),
            child: bodyText(
              TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: bodyColor,
              ),
            ),
          );

    return _buildToolSectionFrame(
      label: label,
      labelColor: labelColor,
      child: bodyWidget,
    );
  }

  /// The label above a tool-detail body, and the spacing around the pair.
  Widget _buildToolSectionFrame({
    required String label,
    required Color labelColor,
    required Widget child,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: labelColor,
              letterSpacing: 0.3,
            ),
          ),
          child,
        ],
      ),
    );
  }

  /// Shell and code calls whose result reads as terminal output.
  bool _isTerminalCall(ToolCall toolCall) {
    final ToolActivityCategory category = toolActivityCategoryOf(toolCall.name);
    return category == ToolActivityCategory.commands ||
        category == ToolActivityCategory.code;
  }

  List<Widget> _buildToolResultSections(ToolCall toolCall, String result) {
    if (_isTerminalCall(toolCall) && !_diffBlockRegex.hasMatch(result)) {
      final ShellResult? shell = shellResultOf(toolCall);
      if (shell != null) {
        return <Widget>[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TerminalBlock(
              command: shell.command,
              output: shell.output,
              exitCode: shell.exitCode,
            ),
          ),
        ];
      }
    }
    // Extract and render any <diff> blocks inline in the expanded result area.
    final diffWidgets = <Widget>[];
    for (final match in _diffBlockRegex.allMatches(result)) {
      try {
        final data = jsonDecode(match.group(1)!) as Map<String, dynamic>;
        diffWidgets.add(
          DiffWidget(
            before: data['before'] as String? ?? '',
            after: data['after'] as String? ?? '',
            title: data['title'] as String?,
            type: data['type'] as String?,
          ),
        );
      } catch (_) {}
    }

    // Strip <diff> blocks from the plain text portion.
    final displayResult = result.replaceAll(_diffBlockRegex, '').trim();

    // If the result is only a diff (nothing else to show), return just the widgets.
    if (displayResult.isEmpty) return diffWidgets;

    // web_search / web_crawl: render formatted source cards (favicon + title +
    // host + snippet) instead of the raw numbered text with its <strong> tags.
    if (toolCall.name == 'web_search' || toolCall.name == 'web_crawl') {
      final sources = parseWebSearchSources(displayResult);
      if (sources.isNotEmpty) {
        final scheme = Theme.of(context).colorScheme;
        return [
          _buildToolSectionFrame(
            label: sources.length == 1 ? 'source' : '${sources.length} sources',
            labelColor: scheme.onSurface.withValues(alpha: 0.7),
            child: WebSearchSourcesCard(
              sources: sources,
              textColor: scheme.onSurface,
              accentColor: scheme.primary,
            ),
          ),
          ...diffWidgets,
        ];
      }
    }

    final stdoutMarker = RegExp(r'^--- stdout ---\s*$', multiLine: true);
    final stderrMarker = RegExp(r'^--- stderr ---\s*$', multiLine: true);
    final stdoutMatch = stdoutMarker.firstMatch(displayResult);
    final stderrMatch = stderrMarker.firstMatch(displayResult);

    if (stdoutMatch != null) {
      final header = displayResult.substring(0, stdoutMatch.start).trim();
      final stdoutStart = stdoutMatch.end;
      final stdoutEnd = stderrMatch?.start ?? displayResult.length;
      final stdout = displayResult.substring(stdoutStart, stdoutEnd).trim();
      final stderr = stderrMatch != null
          ? displayResult.substring(stderrMatch.end).trim()
          : '';

      final out = <Widget>[];
      if (header.isNotEmpty) {
        out.add(_buildToolSection(label: 'result', body: header));
      }
      out.add(
        _buildToolSection(
          label: 'stdout',
          body: stdout.isEmpty ? '(empty)' : stdout,
          mono: true,
        ),
      );
      if (stderr.isNotEmpty) {
        out.add(_buildToolSection(label: 'stderr', body: stderr, mono: true));
      }
      return [...out, ...diffWidgets];
    }

    final isError =
        toolCall.status == ToolCallStatus.error ||
        displayResult.startsWith('Error:');
    final textSections = displayResult.isEmpty
        ? <Widget>[]
        : [
            _buildToolSection(
              label: isError ? 'error' : 'result',
              body: displayResult,
              mono: true,
            ),
          ];
    return [...textSections, ...diffWidgets];
  }

  /// Find the last completed ask_user tool call across all tool call sources.
  ToolCall? _findAskUserToolCall() {
    ToolCall? found;

    // Check contentBlocks first (interleaved layout).
    if (widget.contentBlocks != null) {
      for (final block in widget.contentBlocks!) {
        if (block.type == ContentBlockType.toolCalls &&
            block.toolCalls != null) {
          for (final tc in block.toolCalls!) {
            if (tc.name == 'ask_user' &&
                tc.status == ToolCallStatus.completed) {
              found = tc;
            }
          }
        }
      }
    }

    // Check flat toolCalls list (classic layout).
    if (widget.toolCalls != null) {
      for (final tc in widget.toolCalls!) {
        if (tc.name == 'ask_user' && tc.status == ToolCallStatus.completed) {
          found = tc;
        }
      }
    }

    return found;
  }

  /// Build ask_user interactive option buttons if applicable. Returns
  /// a list of widgets with NO external margin between them or after
  /// them — callers control the gap to neighbouring blocks (typically
  /// the ask_user card is the last block in the bubble).
  List<Widget> _buildAskUserOptions() {
    if (widget.onAskUserAnswer == null) {
      return const [];
    }

    final askUserCall = _findAskUserToolCall();
    if (askUserCall == null) {
      return const [];
    }

    final rawOptions = askUserCall.arguments['options'];
    List<String> options;
    if (rawOptions is List) {
      options = rawOptions
          .map((o) => o.toString().trim())
          .where((s) => s.isNotEmpty)
          .toList();
    } else if (rawOptions is String) {
      try {
        final decoded = jsonDecode(rawOptions);
        if (decoded is List) {
          options = decoded
              .map((o) => o.toString().trim())
              .where((s) => s.isNotEmpty)
              .toList();
        } else {
          return const [];
        }
      } catch (_) {
        return const [];
      }
    } else {
      return const [];
    }

    if (options.isEmpty) {
      return const [];
    }

    return [
      AskUserCard(
        options: options,
        onSelect: widget.onAskUserAnswer!,
        question: (askUserCall.arguments['question'] as Object? ?? '')
            .toString()
            .trim(),
        multiSelect: askUserIsMultiple(askUserCall.arguments['multiple']),
      ),
    ];
  }

  /// Find the last completed request_mcp_server tool call across all sources.
  ToolCall? _findRequestMcpToolCall() {
    ToolCall? found;

    if (widget.contentBlocks != null) {
      for (final block in widget.contentBlocks!) {
        if (block.type == ContentBlockType.toolCalls &&
            block.toolCalls != null) {
          for (final tc in block.toolCalls!) {
            if (tc.name == 'request_mcp_server' &&
                tc.status == ToolCallStatus.completed) {
              found = tc;
            }
          }
        }
      }
    }

    if (widget.toolCalls != null) {
      for (final tc in widget.toolCalls!) {
        if (tc.name == 'request_mcp_server' &&
            tc.status == ToolCallStatus.completed) {
          found = tc;
        }
      }
    }

    return found;
  }

  /// Build the inline MCP Connect card if the last turn asked for a server.
  /// Returns an empty list when there is no callback, no completed
  /// request_mcp_server call, or no id. When the id is a real catalogue
  /// server, a [McpConnectCard] is shown; when it is not (a registry or
  /// hand-added id the model should not have named), a small fallback points
  /// the reader at the MCP servers screen.
  List<Widget> _buildMcpConnectOptions() {
    if (widget.onConnectMcpServer == null) {
      return const [];
    }

    final call = _findRequestMcpToolCall();
    if (call == null) {
      return const [];
    }

    final id = (call.arguments['id'] ?? '').toString().trim();
    if (id.isEmpty) {
      return const [];
    }

    final entry = catalogueEntryById(id);
    if (entry == null) {
      final theme = Theme.of(context);
      return [
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Text(
            'Open Settings → MCP servers to connect this server.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
            ),
          ),
        ),
      ];
    }

    return [
      McpConnectCard(
        entry: entry,
        onConnected: () => widget.onConnectMcpServer!(id),
      ),
    ];
  }
}

/// 950 -> "950", 1234 -> "1.2k", 1500000 -> "1.5M".
String compactTokenCount(int n) {
  if (n < 1000) return '$n';
  if (n < 1000000) return '${(n / 1000).toStringAsFixed(1)}k';
  return '${(n / 1000000).toStringAsFixed(1)}M';
}
