import 'package:chuk_chat/features/artifacts/services/artifact_tag_parser.dart';
import 'package:chuk_chat/features/chat/models/content_block.dart';
import 'package:chuk_chat/features/chat/prompt_cache/prompt_context.dart';
import 'package:chuk_chat/features/tools/models/tool_call.dart';
import 'package:chuk_chat/features/tools/services/tool_enforcer.dart';
import 'package:chuk_chat/features/workspaces/models/workspace_model.dart';

class ToolLoopSession {
  ToolLoopSession({
    required this.latestUserMessage,
    required this.history,
    required this.accessToken,
    required this.enforcer,
    required this.toolCallingEnabled,
    required this.discoveryMode,
    this.baseSystemPrompt,
    this.discoveryContextKey,
    this.modelId,
    this.skipIdentity = false,
    this.nativeToolCalling = false,
    this.userSentAt,
    this.promptSnapshot,
    this.promptEffective,
    this.toolHistory = true,
    List<String> loadedMcpTools = const <String>[],
  }) : turnHistoryStart = history.length,
       firstPassMessage = latestUserMessage,
       loadedMcpTools = List<String>.of(loadedMcpTools);

  String latestUserMessage;

  /// The user message of this turn as the first pass must send it: with its
  /// `[Sent: …]` line and any tagged notes (prompt_context.dart). Set by
  /// `ToolCallHandler.buildInitialSystemPrompt`; the same text goes into the
  /// history on the next pass, so the two requests share the prefix.
  String firstPassMessage;

  /// Length of [history] when the turn started. Entries from here on were
  /// added by this turn's tool loop.
  final int turnHistoryStart;

  /// `sentAt` of the stored user message this turn sends. The `[Sent: …]`
  /// line is made from it, and the turn's [turnContext] is stored under it.
  final String? userSentAt;

  /// The chat's frozen prompt inputs, from the history (null for a chat that
  /// never stored one; the first request then takes it).
  PromptState? promptSnapshot;

  /// The prompt inputs after every note the history already holds.
  final PromptState? promptEffective;

  /// What this turn adds to its user message's `modelContext`.
  final TurnPromptContext turnContext = TurnPromptContext();

  /// Whether the chat replays earlier turns' tool rounds (from the history;
  /// stored in the snapshot when this turn takes it).
  final bool toolHistory;

  /// Index in [history] of this turn's own user message, once a pass put it
  /// there; null before. Later passes put the turn's images into this entry
  /// ([ToolLoopStep.withTurnImages]), and the stored transcript starts
  /// after it.
  int? turnUserIndex;

  /// The system prompt of this chat, built once per turn and re-sent on
  /// every pass, byte for byte.
  String? frozenSystemPrompt;

  /// The chat's workspace persona sends its system prompt raw
  /// (`Workspace.personaComplete`). Set by the send path before
  /// `ToolCallHandler.buildInitialSystemPrompt`; read into the chat's
  /// snapshot at its first request, after that the snapshot's value holds.
  bool personaComplete = false;

  /// The chat's workspace wants the `[Sent: …]` line on user messages
  /// (`Workspace.includeRuntimeContext`). Same freezing as
  /// [personaComplete].
  bool includeRuntimeContext = true;

  /// Whether this turn's user message carries its `[Sent: …]` line: the
  /// snapshot's frozen value; without a snapshot (tool calling off) always
  /// on, the same rule the history builder uses.
  bool get runtimeContextOn => promptSnapshot?.runtimeContextOn ?? true;

  /// Whether this chat frames injected context in `<system-reminder>`
  /// blocks (frozen in the snapshot; off for older chats).
  bool get remindersOn => promptSnapshot?.remindersOn ?? false;

  /// Whether large MCP servers' tools load on demand in this chat: native
  /// tool calling and a snapshot that records the catalog
  /// (mcp_on_demand.dart). Older chats keep every MCP tool in `tools[]`.
  bool get mcpOnDemand =>
      nativeToolCalling && (promptSnapshot?.mcpOnDemand ?? false);

  /// On-demand MCP tools loaded in this chat (registered names), in load
  /// order. They follow the other tools in `tools[]`, in this order.
  final List<String> loadedMcpTools;

  /// Takes the persona flags of the chat's [workspace] (null: none, the
  /// defaults). Call before `ToolCallHandler.buildInitialSystemPrompt`.
  void applyWorkspace(Workspace? workspace) {
    personaComplete = workspace?.complete ?? false;
    includeRuntimeContext = workspace?.includeRuntimeContext ?? true;
  }

  bool _contextPrepared = false;

  /// Claim the turn before asynchronous context retrieval starts. Never
  /// append the same prompt notes twice when more passes follow.
  bool beginContextPreparation() {
    if (_contextPrepared) return false;
    _contextPrepared = true;
    return true;
  }

  bool get contextPrepared => _contextPrepared;

  /// Consume an unverified answer exactly once, including any artifacts.
  ({String content, String reasoning, List<ParsedArtifactTag> artifacts})?
  takeFactCheckCandidate() {
    final content = factCheckCandidate;
    if (content == null) return null;
    final candidate = (
      content: content,
      reasoning: factCheckCandidateReasoning,
      artifacts: factCheckArtifacts,
    );
    factCheckCandidate = null;
    factCheckCandidateReasoning = '';
    factCheckArtifacts = const [];
    return candidate;
  }

  final List<Map<String, dynamic>> history;
  final String accessToken;
  final ToolEnforcer enforcer;
  final bool toolCallingEnabled;
  final bool discoveryMode;
  final String? baseSystemPrompt;
  final String? discoveryContextKey;

  /// Currently-selected model id. When set, the per-model system prompt
  /// configuration (if any) is merged into the final system prompt.
  final String? modelId;

  /// When true, the identity section (Soul/User/Memory) is not injected
  /// into the system prompt. Used for assistants with memory disabled.
  final bool skipIdentity;

  /// When true, tools are exposed to the model natively (the request carries a
  /// `tools[]` array and the provider streams structured `tool_calls`), so the
  /// system prompt omits the prompt-based `<tool_call>` protocol and per-tool
  /// prose. When false, the legacy prompt-based scheme applies (fallback).
  final bool nativeToolCalling;

  final List<Map<String, dynamic>> discoveredTools = [];
  final Set<String> discoveredToolNames = {};

  /// Skills activated via the `skill` tool, oldest first. A body is sent
  /// once, as a `<skill_content>` user message after the round that loaded
  /// it, never in the system prompt. Ordered (not a Set) so eviction can drop
  /// the least-recently activated one.
  final List<String> activeSkillNames = [];

  /// Skill bodies loaded in the round being run, appended to the history
  /// after its tool results.
  final List<SkillContent> pendingSkillContents = [];

  final List<ToolCall> toolCalls = [];

  /// Content blocks produced as side-effects of tool calls in this loop
  /// (e.g. a places lookup emits a `<map>` block). These are
  /// surfaced to the streaming handler via `ToolLoopResult.producedBlocks`,
  /// which slices the new items off this list each round.
  final List<ContentBlock> producedBlocks = [];

  int emptyFinalRecoveryAttempts = 0;
  int malformedToolProtocolRecoveryAttempts = 0;
  int truncatedCompletionRecoveryAttempts = 0;
  int deferredActionRecoveryAttempts = 0;
  int nonFinalTurnRecoveryAttempts = 0;
  int factCheckRecoveryAttempts = 0;

  /// Rounds with at least one call that repeated a lookup this turn already
  /// held. The first is answered from the held results with a note; a second
  /// means the model ignored the note, and the tools close (see
  /// [toolsClosed]). A round that mixes a repeat with a new call counts too,
  /// or a model could add one new call per round and never be stopped.
  int repeatedLookupRounds = 0;

  /// Set when the model kept repeating lookups it already had. The next pass
  /// goes out with no tool definitions, so the model can only answer.
  bool toolsClosed = false;

  /// Set by the stream driver when its own pass budget is nearly used up.
  /// Acts like [toolsClosed]: the next tool request gets the forced final
  /// pass instead of running.
  bool finalAnswerRequested = false;

  /// Forced final passes sent this turn (see `kForcedFinalAnswerNote`).
  int forcedFinalPasses = 0;

  /// True once the model may not call tools any more this turn.
  bool get toolsShut => toolsClosed || finalAnswerRequested;

  /// The tool-grounded candidate answer captured just before a fact-check
  /// ([VERIFY]) pass, plus its reasoning. The verify pass keeps this as the
  /// final answer unless it emits an explicit `[CORRECTED]` replacement — so a
  /// model that merely acknowledges the check (instead of re-emitting the
  /// answer) can never blank out a valid grounded answer. Consumed (set back to
  /// null) when the fact-check resolves.
  String? factCheckCandidate;
  String factCheckCandidateReasoning = '';
  List<ParsedArtifactTag> factCheckArtifacts = const [];
}

class ToolLoopStep {
  const ToolLoopStep({
    required this.message,
    required this.history,
    required this.systemPrompt,
    this.turnUserIndex,
    this.passImages,
  });

  final String message;
  final List<Map<String, dynamic>> history;
  final String? systemPrompt;

  /// Index in [history] of the turn's own user message (null when no pass
  /// put it there yet).
  final int? turnUserIndex;

  /// The images to send with [message]. Only set by [withTurnImages].
  final List<String>? passImages;

  /// This step with the turn's images ([images], storage paths or data
  /// URLs) in the turn's own history entry, in their order, and none sent
  /// with [message]. Sent with [message], the images landed on the tool
  /// results (prompt-based mode) or on an empty user message (native mode),
  /// and the turn's entry differed from the first pass's. When the turn's
  /// entry is not in [history], the images go with [message] as before.
  ToolLoopStep withTurnImages(List<String>? images) {
    if (images == null || images.isEmpty) return this;
    final index = turnUserIndex;
    if (index == null || index < 0 || index >= history.length) {
      return ToolLoopStep(
        message: message,
        history: history,
        systemPrompt: systemPrompt,
        turnUserIndex: turnUserIndex,
        passImages: images,
      );
    }
    final entry = history[index];
    final content = entry['content'];
    final out = List<Map<String, dynamic>>.of(history);
    out[index] = <String, dynamic>{
      ...entry,
      'content': userContentWithImages(
        content is String ? content : '',
        images,
      ),
    };
    return ToolLoopStep(
      message: message,
      history: out,
      systemPrompt: systemPrompt,
      turnUserIndex: index,
    );
  }
}

/// One segment in the model's interleaved output for a single round.
///
/// When the model emits text, then a tool_call, then more text, then
/// another tool_call (and so on), the renderer needs the original order
/// to display intro/outro text around each tool. A segment is either
/// a text chunk or a single tool call.
class RoundSegment {
  const RoundSegment._({this.text, this.toolCall});

  factory RoundSegment.text(String text) => RoundSegment._(text: text);
  factory RoundSegment.toolCall(ToolCall tc) => RoundSegment._(toolCall: tc);

  final String? text;
  final ToolCall? toolCall;

  bool get isText => text != null;
  bool get isToolCall => toolCall != null;
}

class ToolLoopResult {
  const ToolLoopResult._({
    required this.shouldContinue,
    this.nextStep,
    this.finalContent,
    this.inlineArtifacts = const [],
    this.finalReasoning,
    this.interimContent,
    this.interimBeforeToolCalls = false,
    this.toolCalls = const [],
    this.interleavedSegments = const [],
    this.producedBlocks = const [],
  });

  factory ToolLoopResult.continueWith({
    required ToolLoopStep nextStep,
    String? interimContent,
    bool interimBeforeToolCalls = false,
    List<ToolCall> toolCalls = const [],
    List<RoundSegment> interleavedSegments = const [],
    List<ContentBlock> producedBlocks = const [],
  }) {
    return ToolLoopResult._(
      shouldContinue: true,
      nextStep: nextStep,
      interimContent: interimContent,
      interimBeforeToolCalls: interimBeforeToolCalls,
      toolCalls: toolCalls,
      interleavedSegments: interleavedSegments,
      producedBlocks: producedBlocks,
    );
  }

  factory ToolLoopResult.finalAnswer({
    required String content,
    required String reasoning,
    List<ParsedArtifactTag> inlineArtifacts = const [],
    List<ToolCall> toolCalls = const [],
    List<ContentBlock> producedBlocks = const [],
  }) {
    return ToolLoopResult._(
      shouldContinue: false,
      finalContent: content,
      inlineArtifacts: inlineArtifacts,
      finalReasoning: reasoning,
      toolCalls: toolCalls,
      producedBlocks: producedBlocks,
    );
  }

  final bool shouldContinue;
  final ToolLoopStep? nextStep;
  final String? finalContent;

  /// Complete pages kept separately from prose, so voice playback, chat
  /// history and notifications never receive raw artifact markup.
  final List<ParsedArtifactTag> inlineArtifacts;
  final String? finalReasoning;
  final String? interimContent;
  final bool interimBeforeToolCalls;
  final List<ToolCall> toolCalls;

  /// Ordered list of text/tool segments produced this round. Empty when the
  /// round was not interleaved (no text between tool calls). When non-empty,
  /// renderers should prefer this over [interimContent] + [toolCalls] to
  /// preserve the model's original ordering.
  final List<RoundSegment> interleavedSegments;

  /// New content blocks produced as side-effects of tool calls during this
  /// round (e.g. a places lookup -> `<map>` block). Streaming
  /// handlers should append these to the assistant message's content blocks
  /// so the user sees the artifact inline.
  final List<ContentBlock> producedBlocks;
}
