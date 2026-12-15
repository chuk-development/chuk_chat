// lib/features/connectors/mcp/mcp_on_demand.dart
//
// MCP tools on demand (ideas #95 and #3 of
// docs/research/DEEPSEEK_HARNESS_DIFF_2026-12.md).
//
// A large connector (many tools, or big input schemas) costs more in
// `tools[]` than the whole conversation, on every request. Such a server
// registers one loader tool, `<id>__load_tools`, and a catalog: one line per
// tool in a system prompt section (`## MCP TOOL CATALOG`). The model loads
// the tools it needs; a loaded tool joins `tools[]` at the end, in load
// order, and stays there for the rest of the chat. So `tools[]` changes only
// when the model loads something. Small servers stay eager.
//
// Only the native tool path uses this. The prompt-based path finds MCP tools
// through `find_tools` and never lists the loader. A chat whose snapshot has
// no catalog (`PromptState.mcpTools` null, started before this existed)
// keeps every MCP tool in `tools[]`, so its prefix never changes.
//
// Rejected (harness note): a proxy `call_mcp_tool` loses the schemas; the
// catalog inside the loader's description breaks OpenAI's 1024-character
// limit on a description.
//
// Pure Dart apart from the model classes: no Flutter, no storage.

import 'dart:convert';

import 'package:chuk_chat/features/tools/models/client_tool.dart';
import 'package:chuk_chat/features/chat/prompt_cache/prompt_context.dart';

/// A server whose tool definitions are larger than this (JSON characters,
/// all tools together) loads its tools on demand.
const int kMcpOnDemandSchemaChars = 20000;

/// A server with more tools than this loads its tools on demand.
const int kMcpOnDemandToolCount = 30;

/// The longest catalog line description, in characters (code points).
const int kMcpCatalogDescriptionChars = 140;

/// `ClientTool.config` key of a loader tool. Value: the server's name.
const String kMcpLoaderConfigKey = 'mcp_loader';

/// `ClientTool.config` key of an on-demand tool. Value: its loader's name.
const String kMcpDeferredConfigKey = 'mcp_deferred';

/// `ClientTool.config` key of an on-demand tool's catalog line text.
const String kMcpCatalogLineConfigKey = 'mcp_line';

/// The tool name the loader of a server gets, before the connection's
/// prefix (`McpConnection.toolNameFor`).
const String kMcpLoaderToolSuffix = '_load_tools';

/// Whether a server with [tools] (as registered, before any loader) loads
/// them on demand.
bool mcpServerIsOnDemand(List<ClientTool> tools) {
  if (tools.length > kMcpOnDemandToolCount) return true;
  var chars = 0;
  for (final tool in tools) {
    chars += jsonEncode(tool.toOpenAiFunction()).length;
    if (chars > kMcpOnDemandSchemaChars) return true;
  }
  return false;
}

/// Whether [tool] is the loader tool of an on-demand server.
bool isMcpLoaderTool(ClientTool tool) =>
    tool.config.containsKey(kMcpLoaderConfigKey);

/// The loader name of an on-demand tool, or null for any other tool.
String? mcpDeferredLoaderOf(ClientTool tool) =>
    tool.config[kMcpDeferredConfigKey];

/// The first line of [description], at most [kMcpCatalogDescriptionChars]
/// code points, so one long description cannot blow up the catalog.
String mcpCatalogDescription(String description) {
  final first = description
      .split('\n')
      .map((l) => l.trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => '');
  final runes = first.runes.toList(growable: false);
  if (runes.length <= kMcpCatalogDescriptionChars) return first;
  return '${String.fromCharCodes(runes.take(kMcpCatalogDescriptionChars - 3))}...';
}

/// [tool] marked as on demand under [loader], with its catalog line text.
ClientTool mcpDeferredTool(ClientTool tool, {required String loader}) =>
    ClientTool(
      id: tool.id,
      name: tool.name,
      description: tool.description,
      parameters: tool.parameters,
      type: tool.type,
      tags: tool.tags,
      config: <String, String>{
        ...tool.config,
        kMcpDeferredConfigKey: loader,
        kMcpCatalogLineConfigKey: tool.config[kMcpCatalogLineConfigKey] ?? '',
      },
    );

/// The loader tool of server [server] with [toolCount] tools.
ClientTool mcpLoaderTool({
  required String name,
  required String server,
  required int toolCount,
  List<String> tags = const <String>[],
}) => ClientTool(
  name: name,
  description:
      'Loads tools of the "$server" connector ($toolCount tools). Its tool '
      'names are listed under MCP TOOL CATALOG. Pass the exact names you '
      'need. They can be called from your next step on and stay loaded for '
      'this chat. Load only what the task needs.',
  parameters: const <String, dynamic>{
    'type': 'object',
    'properties': <String, dynamic>{
      'tools': <String, dynamic>{
        'type': 'array',
        'items': <String, dynamic>{'type': 'string'},
        'description': 'Tool names from the catalog, exactly as listed.',
      },
    },
    'required': <String>['tools'],
  },
  type: ToolType.mcp,
  tags: tags,
  config: <String, String>{kMcpLoaderConfigKey: server},
);

/// The catalogs of every on-demand server in [registered], sorted by loader
/// name, each with its lines sorted by tool name. The same tools give the
/// same catalogs, whatever the registration order.
List<McpToolCatalog> mcpCatalogsOf(Iterable<ClientTool> registered) {
  final loaders = <String, String>{};
  final byLoader = <String, List<ClientTool>>{};
  for (final tool in registered) {
    if (isMcpLoaderTool(tool)) {
      loaders[tool.name] = tool.config[kMcpLoaderConfigKey] ?? tool.name;
      continue;
    }
    final loader = mcpDeferredLoaderOf(tool);
    if (loader == null) continue;
    (byLoader[loader] ??= <ClientTool>[]).add(tool);
  }
  final names = loaders.keys.toList()..sort();
  return <McpToolCatalog>[
    for (final loader in names)
      McpToolCatalog(
        server: loaders[loader] ?? loader,
        loader: loader,
        lines: [
          for (final tool
              in (byLoader[loader] ?? const <ClientTool>[]).toList()
                ..sort((a, b) => a.name.compareTo(b.name)))
            _catalogLine(tool),
        ],
      ),
  ];
}

String _catalogLine(ClientTool tool) {
  final text = tool.config[kMcpCatalogLineConfigKey] ?? '';
  return text.isEmpty ? '- ${tool.name}' : '- ${tool.name}: $text';
}

/// The `## MCP TOOL CATALOG` section of the system prompt. Also the body of
/// an `[mcp tools updated]` note. Empty for no catalogs.
String mcpToolCatalogSection(List<McpToolCatalog> catalogs) {
  if (catalogs.isEmpty) return '';
  final buffer = StringBuffer()
    ..writeln()
    ..writeln('## MCP TOOL CATALOG')
    ..writeln(
      'These connectors have many tools, so their tools are not loaded yet. '
      'To use one, call the connector\'s loader tool with the tool names you '
      'need, then call the tools. A loaded tool stays loaded for this chat.',
    );
  for (final catalog in catalogs) {
    buffer
      ..writeln()
      ..writeln('### ${catalog.server} (loader: ${catalog.loader})');
    for (final line in catalog.lines) {
      buffer.writeln(line);
    }
  }
  return buffer.toString();
}

/// The note that replaces the MCP TOOL CATALOG of the system prompt.
String mcpToolsUpdatedNote(List<McpToolCatalog> catalogs) {
  if (catalogs.isEmpty) {
    return '[mcp tools updated] No connector loads its tools on demand any '
        'more. Ignore the MCP TOOL CATALOG of the system prompt.';
  }
  return '[mcp tools updated] This catalog replaces the MCP TOOL CATALOG of '
          'the system prompt.\n${mcpToolCatalogSection(catalogs)}'
      .trimRight();
}

/// The requested tool names of a loader call: a list, or one string with
/// commas.
List<String> mcpLoaderRequestedNames(Map<String, dynamic> arguments) {
  final raw = arguments['tools'] ?? arguments['names'] ?? arguments['tool'];
  final names = <String>[
    if (raw is List)
      for (final e in raw) e.toString()
    else if (raw is String)
      ...raw.split(','),
  ];
  return <String>{
    for (final n in names)
      if (n.trim().isNotEmpty) n.trim(),
  }.toList();
}
