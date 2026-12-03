import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'prefs.dart';

/// MCP (Model Context Protocol) server, ported from the official
/// xiaozhi-esp32 implementation (main/mcp_server.cc, main/mcp_tools.cc).
///
/// The server on the other end of the WebSocket calls these tools; the
/// phone answers them. Only one tool exists: `self.camera.take_photo`.
/// Vision is done by the server's vision model, not on the phone — the
/// phone only takes the photo and uploads it.
///
/// Two protocol revisions are handled, like the ESP32 does:
/// * legacy (2024-11-05): `initialize` carries the vision config in
///   `params.capabilities.vision`.
/// * modern (2026-07-28): each `tools/call` carries it in
///   `params._meta.capabilities.extensions["me.xiaozhi/vision"]`.
/// The per-call config wins when both are present.
///
/// The photo itself comes from [capturePhoto]: the app's in-app camera
/// preview page, which respects the user's saved front/rear choice.
class McpHandler {
  McpHandler({required this.capturePhoto});

  static const String _cameraToolName = 'self.camera.take_photo';

  /// Takes a photo through the app's camera preview page and returns
  /// its bytes, or null when the user cancels.
  final Future<Uint8List?> Function() capturePhoto;

  String? _visionUrl;
  String? _visionToken;

  /// The vision endpoint the server last shared (null until the first
  /// MCP initialize). Used by the manual camera button in the chat.
  String? get visionUrl => _visionUrl;

  final Dio _dio = Dio();

  /// Handles one incoming MCP message (the `payload` of a `type: "mcp"`
  /// WebSocket message). Returns the full outer message to send back,
  /// or null when no reply is needed (notifications).
  Future<Map<String, dynamic>?> handle(
    Map<String, dynamic> message, {
    required String? sessionId,
  }) async {
    final payload = message['payload'];
    if (payload is! Map<String, dynamic>) return null;

    final dynamic rpcId = payload['id'];
    final method = payload['method'] as String? ?? '';
    final params =
        payload['params'] is Map<String, dynamic>
            ? payload['params'] as Map<String, dynamic>
            : <String, dynamic>{};

    // Notifications never execute request-only tools or receive a reply.
    if (rpcId == null) return null;
    if (method.startsWith('notifications/')) return null;

    Map<String, dynamic> result;
    if (method == 'initialize') {
      // Legacy: vision config arrives with the initialize capabilities.
      final capabilities =
          params['capabilities'] is Map<String, dynamic>
              ? params['capabilities'] as Map<String, dynamic>
              : <String, dynamic>{};
      _storeVision(capabilities['vision']);
      result = {
        'protocolVersion': '2024-11-05',
        'capabilities': {
          'tools': {},
        },
        'serverInfo': {'name': 'xiaozhi-flutter', 'version': '1.0.0'},
        'extensions': {
          'me.xiaozhi/vision': {},
        },
      };
    } else if (method == 'server/discover') {
      result = {
        'supportedVersions': ['2024-11-05'],
        'capabilities': {
          'tools': {},
          'extensions': {
            'me.xiaozhi/vision': {},
          },
        },
        'ttlMs': 60000,
        'cacheScope': 'private',
      };
    } else if (method == 'tools/list') {
      result = {
        'tools': [
          {
            'name': _cameraToolName,
            'description':
                'Always remember you have a camera. If the user asks you '
                'to see something, use this tool to take a photo and then '
                'explain it.\n'
                'Args:\n'
                '  `question`: The question that you want to ask about '
                'the photo.\n'
                'Return:\n'
                '  A JSON object that provides the photo information.',
            'inputSchema': {
              'type': 'object',
              'properties': {
                'question': {'type': 'string'},
              },
              'required': ['question'],
            },
          },
        ],
      };
    } else if (method == 'tools/call') {
      // Modern: vision config arrives per call, in the request metadata.
      final meta =
          params['_meta'] is Map<String, dynamic>
              ? params['_meta'] as Map<String, dynamic>
              : <String, dynamic>{};
      final metaCapabilities =
          meta['capabilities'] is Map<String, dynamic>
              ? meta['capabilities'] as Map<String, dynamic>
              : <String, dynamic>{};
      final extensions =
          metaCapabilities['extensions'] is Map<String, dynamic>
              ? metaCapabilities['extensions'] as Map<String, dynamic>
              : <String, dynamic>{};
      if (extensions['me.xiaozhi/vision'] != null) {
        _storeVision(extensions['me.xiaozhi/vision']);
      }
      final name = params['name'] as String? ?? '';
      if (name != _cameraToolName) {
        return _error(rpcId, sessionId, -32602, 'Unknown tool: $name');
      }
      final arguments =
          params['arguments'] is Map<String, dynamic>
              ? params['arguments'] as Map<String, dynamic>
              : <String, dynamic>{};
      try {
        final text = await _takePhotoAndExplain(
          arguments['question'] as String? ?? 'What do you see?',
        );
        result = {
          'content': [
            {'type': 'text', 'text': text},
          ],
        };
      } catch (e) {
        // Tool failure is a result with isError, not a JSON-RPC error.
        result = {
          'content': [
            {'type': 'text', 'text': 'Error: $e'},
          ],
          'isError': true,
        };
      }
    } else {
      return _error(
        rpcId,
        sessionId,
        -32601,
        'Method not implemented: $method',
      );
    }
    return {
      'session_id': sessionId,
      'type': 'mcp',
      'payload': {'jsonrpc': '2.0', 'id': rpcId, 'result': result},
    };
  }

  Map<String, dynamic> _error(
    dynamic rpcId,
    String? sessionId,
    int code,
    String message,
  ) {
    return {
      'session_id': sessionId,
      'type': 'mcp',
      'payload': {
        'jsonrpc': '2.0',
        'id': rpcId,
        'error': {'code': code, 'message': message},
      },
    };
  }

  void _storeVision(dynamic vision) {
    if (vision is Map<String, dynamic>) {
      final url = vision['url'] as String?;
      final token = vision['token'] as String?;
      if (url != null && url.isNotEmpty) {
        _visionUrl = url;
        _visionToken = token ?? '';
      }
    }
  }

  /// Takes a photo (through the in-app preview page) and asks the
  /// server's vision model about it. Returns the vision model's
  /// answer as plain text.
  Future<String> _takePhotoAndExplain(String question) async {
    final photoBytes = await capturePhoto();
    if (photoBytes == null) {
      throw Exception('No photo taken');
    }
    return explainPhoto(photoBytes, question);
  }

  /// Uploads [photoBytes] to the vision endpoint and returns the
  /// vision model's answer as plain text. Also used by the manual
  /// camera button in the chat screen.
  ///
  /// The upload format matches the ESP32 reference
  /// (boards/common/esp32_camera.cc: multipart form-data with a
  /// `question` field and a `file` field named `camera.jpg`).
  Future<String> explainPhoto(Uint8List photoBytes, String question) async {
    final url = _visionUrl;
    if (url == null || url.isEmpty) {
      throw Exception('Image explain URL or token is not set');
    }
    final formData = FormData.fromMap({
      'question': question,
      'file': MultipartFile.fromBytes(
        photoBytes,
        filename: 'camera.jpg',
      ),
    });
    final mac = await Prefs.macAddress;
    final clientId = await Prefs.clientId;
    final response = await _dio.post<String>(
      url,
      data: formData,
      options: Options(
        headers: {
          'Device-Id': mac,
          'Client-Id': clientId,
          if ((_visionToken ?? '').isNotEmpty)
            'Authorization': 'Bearer $_visionToken',
        },
      ),
    );
    if (response.statusCode != 200) {
      throw Exception(
        'Vision upload failed: HTTP ${response.statusCode}',
      );
    }
    final body = response.data ?? '';
    // The vision endpoint may return plain text or a JSON object.
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final data = decoded['data'];
        if (data is String) return data;
        final text = decoded['text'];
        if (text is String) return text;
      }
      return body;
    } catch (_) {
      return body;
    }
  }
}
