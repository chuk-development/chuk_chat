// lib/features/tools/services/tool_concurrency.dart
//
// Which calls of one model response run at the same time.
//
// The rule is the one Claude Code and Codex use: a call of a tool that only
// reads (concurrency-safe) may run beside other such calls; any other call
// is a barrier and runs alone, after everything before it finished and
// before anything after it starts. Results always go back to the model in
// the order of the calls.

/// Most calls of one round that run at the same time. Claude Code's default
/// (`CLAUDE_CODE_MAX_TOOL_USE_CONCURRENCY`) is 10 as well.
const int kMaxParallelToolCalls = 10;

/// The calls to start together when the loop reaches call [start]: [start]
/// itself and the concurrency-safe calls right after it, up to the next
/// barrier, at most [max] of them.
///
/// [isSafe] says whether call `i` may run beside others; a call that is not
/// safe ends the run. [isStartable] says whether call `i` runs at all (a
/// malformed call, a repeat or a second copy of a lookup is answered without
/// running): those are skipped and do not count against [max]. Returns an
/// empty list when call [start] is not safe or not startable; the caller
/// then runs it alone.
List<int> parallelRunFrom({
  required int start,
  required int length,
  required bool Function(int index) isSafe,
  required bool Function(int index) isStartable,
  int max = kMaxParallelToolCalls,
}) {
  if (start < 0 || start >= length) return const <int>[];
  if (!isSafe(start) || !isStartable(start)) return const <int>[];
  final run = <int>[];
  for (var i = start; i < length && run.length < max; i++) {
    if (!isSafe(i)) break;
    if (!isStartable(i)) continue;
    run.add(i);
  }
  return run;
}
