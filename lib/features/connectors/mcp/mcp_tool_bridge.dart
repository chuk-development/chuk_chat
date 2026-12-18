// lib/features/connectors/mcp/mcp_tool_bridge.dart
//
// Connected servers become ordinary tools.
//
// Connected servers' tools are registered with the same executor the
// built-in ones use, so they are found through `find_tools` (prompt-based
// path) and called through the same path. On the native path they go into
// `tools[]`; a large server's tools load on demand instead
// (mcp_on_demand.dart).

import 'package:chuk_chat/features/tools/models/client_tool.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_on_demand.dart';
import 'package:chuk_chat/features/connectors/mcp/mcp_service.dart';
import 'package:chuk_chat/features/tools/services/tool_executor.dart';

/// Register the tools of every connected server, replacing whatever was
/// registered before.
///
/// A large server (`mcpServerIsOnDemand`) also registers its loader tool,
/// and its tools are marked on demand (mcp_on_demand.dart): the native tool
/// path keeps them out of `tools[]` until the model loads them.
void syncMcpTools(ToolExecutor executor) {
  for (final tool in executor.allRegisteredTools) {
    if (tool.type == ToolType.mcp) executor.unregisterTool(tool.name);
  }

  for (final connection in McpService.connections.value) {
    final tools = <ClientTool>[
      for (final tool in connection.tools)
        ClientTool(
          name: connection.toolNameFor(tool.name),
          description: tool.description.trim().isEmpty
              ? '${connection.name}: ${tool.name}'
              : '${connection.name}: ${tool.description}',
          parameters: tool.inputSchema,
          type: ToolType.mcp,
          tags: _tagsFor(connection.name, connection.id, tool.name),
          config: <String, String>{
            kMcpCatalogLineConfigKey: mcpCatalogDescription(tool.description),
            if (tool.readOnly) kMcpReadOnlyConfigKey: 'true',
          },
        ),
    ];
    if (tools.isNotEmpty && mcpServerIsOnDemand(tools)) {
      final loader = connection.toolNameFor(kMcpLoaderToolSuffix);
      for (final tool in tools) {
        executor.registerTool(mcpDeferredTool(tool, loader: loader));
      }
      executor.registerTool(
        mcpLoaderTool(
          name: loader,
          server: connection.name,
          toolCount: tools.length,
          tags: _tagsFor(connection.name, connection.id, 'load tools'),
        ),
      );
    } else {
      tools.forEach(executor.registerTool);
    }
  }
}

/// Config key of an MCP tool its server marks read-only.
const String kMcpReadOnlyConfigKey = 'mcp_read_only';

/// Whether [tool] is an MCP tool its server marks read-only, so its calls
/// may run beside other read-only calls of the same round. Browser tools
/// never: they share one page.
bool isMcpReadOnlyTool(ClientTool tool) =>
    tool.type == ToolType.mcp &&
    tool.config[kMcpReadOnlyConfigKey] == 'true' &&
    !tool.name.startsWith('browser_') &&
    !tool.name.contains('__browser_');

/// Keep an executor in step with the connections for as long as it lives.
void watchMcpConnections(ToolExecutor executor) {
  McpService.connections.addListener(() => syncMcpTools(executor));
}

/// What `find_tools` matches on: the server, and the words of the tool name.
List<String> _tagsFor(String serverName, String id, String toolName) {
  final words = toolName
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9]+'))
      .where((w) => w.length > 2);
  return <String>{
    id,
    ...serverName.toLowerCase().split(RegExp(r'\s+')),
    ...words,
    'mcp',
    'connector',
  }.where((tag) => tag.isNotEmpty).toList();
}
