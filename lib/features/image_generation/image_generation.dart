import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:chuk_chat/core/network/http_status_error.dart';
import 'package:chuk_chat/core/network/multiplex_tool_proxy.dart';
import 'package:chuk_chat/shared/feedback/error_feedback.dart';

/// Shared helper: send a multipart POST to an image generation endpoint
/// and return the IMAGE: result string. When a multiplex chat session
/// is open the request is forwarded over /v2/ws instead — same payload,
/// no HTTP round-trip.
Future<String> _generateImageRequest({
  required String? serverHttpUrl,
  required String? accessToken,
  required String endpoint,
  required Map<String, String> fields,
  required String muxTool,
  required String modelName,
}) async {
  final baseUrl = serverHttpUrl;
  if (baseUrl == null || baseUrl.trim().isEmpty) {
    return 'Error: Not connected to server';
  }

  try {
    Map<String, dynamic>? data;
    final mux = await tryToolViaMultiplex(
      tool: muxTool,
      payload: Map<String, dynamic>.from(fields),
    );
    if (mux.isError) {
      return 'Image generation error: ${mux.error}';
    }
    if (mux.isOk) {
      data = mux.body;
    } else {
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$baseUrl$endpoint'),
      )..fields.addAll(fields);

      if (accessToken != null && accessToken.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $accessToken';
      }

      final streamed = await request.send().timeout(
        const Duration(seconds: 120),
      );
      final response = await http.Response.fromStream(streamed);

      if (response.statusCode != 200) {
        try {
          final errBody = jsonDecode(response.body) as Map<String, dynamic>;
          final detail =
              errBody['detail'] ?? errBody['error'] ?? 'Unknown error';
          return 'Image generation error: $detail';
        } catch (_) {
          // The status picks a plain sentence; it is never shown (CHAT-434).
          return 'Image generation error: '
              '${_plainReason(HttpStatusError(response.statusCode))}';
        }
      }

      data = jsonDecode(response.body) as Map<String, dynamic>;
    }
    if (data == null) {
      return 'Image generation error: empty response';
    }

    final imageUrl = (data['image_url'] as String? ?? '').trim();
    if (imageUrl.isEmpty) {
      return 'Image generation error: no image URL returned';
    }

    final billing = data['billing'] as Map<String, dynamic>?;
    final result = {
      'url': imageUrl,
      'width': data['width'],
      'height': data['height'],
      'seed': data['seed'],
      'prompt': data['prompt'] ?? fields['prompt'],
      'image_size': fields['image_size'],
      'model': modelName,
      if (data['source_url'] != null) 'source_url': data['source_url'],
      if (billing != null) ...{
        'cost_eur': billing['cost_eur'],
        'megapixels': billing['megapixels'],
      },
    };
    return 'IMAGE:${jsonEncode(result)}';
  } catch (error, stack) {
    logUserError(error, stack, 'image generation');
    return 'Image generation failed: ${_plainReason(error)}';
  }
}

/// [error] as one plain English sentence: what the reader of the tool card
/// sees, never the exception text (CHAT-434).
String _plainReason(Object error) =>
    describeUserError(null, classifyError(error));

/// Human-readable display names per generator key. Adding a model = one entry
/// here (and the matching server registry entry). The single `generate_image`
/// tool routes everything through `/v1/ai/image/generate` (mux: image_generate).
/// The server runs every model on OpenRouter with Zero Data Retention.
const Map<String, String> imageModelDisplayNames = {
  'krea': 'Krea 2 Large',
  'turbo': 'Krea 2 Medium Turbo',
  'hunyuan': 'Hunyuan Image 3.5',
  'seedream': 'Seedream 5 Lite',
  'edit': 'Krea K3 Edit',
};

/// Default generator key when the model omits or blanks `model`.
const String defaultImageModel = 'krea';

/// Old generator keys that map onto the current lineup. The server accepts
/// them too; the client folds them here so the display name is current.
const Map<String, String> legacyImageModelAliases = {
  'quality': 'krea',
  'flux': 'krea',
  'ideogram': 'seedream',
  'k3': 'edit',
};

/// Normalises a generator key: trims, lower-cases, maps legacy aliases and
/// falls back to [defaultImageModel] for an empty value. Unknown keys are
/// returned unchanged so the caller can report them.
String normalizeImageModel(String? raw) {
  final key = (raw ?? '').trim().toLowerCase();
  if (key.isEmpty) return defaultImageModel;
  return legacyImageModelAliases[key] ?? key;
}

/// Single image generation/editing tool. `args['model']` selects the
/// generator; only the params relevant to that model are forwarded.
Future<String> executeGenerateImage({
  required String? serverHttpUrl,
  required String? accessToken,
  required Map<String, dynamic> args,
}) async {
  final model = normalizeImageModel(args['model'] as String?);
  final modelName = imageModelDisplayNames[model];
  if (modelName == null) {
    return 'Error: unknown image model "$model". '
        'Valid: ${imageModelDisplayNames.keys.join(', ')}.';
  }

  final prompt = (args['prompt'] as String? ?? '').trim();
  if (prompt.isEmpty) {
    return 'Error: "prompt" parameter required';
  }

  final fields = <String, String>{'model': model, 'prompt': prompt};

  if (model == 'edit') {
    final imageUrl = (args['image_url'] as String? ?? '').trim();
    if (imageUrl.isEmpty) {
      return 'Error: "image_url" parameter required for model "edit" — '
          'provide the URL of the image to edit (up to 8 URLs, one per line)';
    }
    fields['image_url'] = imageUrl;
    fields['image_size'] = (args['image_size'] as String? ?? 'auto').trim();
  } else {
    // aspect_ratio overrides the image_size preset.
    final aspectRatio = (args['aspect_ratio'] as String?)?.trim();
    if (aspectRatio != null && aspectRatio.isNotEmpty) {
      fields['aspect_ratio'] = aspectRatio;
    } else {
      fields['image_size'] = (args['image_size'] as String? ?? 'landscape_4_3')
          .trim();
    }
  }

  return _generateImageRequest(
    serverHttpUrl: serverHttpUrl,
    accessToken: accessToken,
    endpoint: '/v1/ai/image/generate',
    muxTool: 'image_generate',
    modelName: modelName,
    fields: fields,
  );
}
