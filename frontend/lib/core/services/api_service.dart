import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../utils/constants.dart';

enum ApiErrorKind { timeout, network, server, badResponse }

class ApiException implements Exception {
  ApiException(this.message, this.kind, {this.statusCode});

  final String message;
  final ApiErrorKind kind;
  final int? statusCode;

  @override
  String toString() => 'ApiException($kind, $statusCode): $message';
}

/// Result of a `/compose` call. Each field is non-null only when the
/// corresponding flag was requested.
class ComposeResult {
  ComposeResult({this.title, this.refined});

  final String? title;
  final String? refined;
}

/// One speaker turn from a diarized `/transcribe` response.
/// Wire shape mirrors the FastAPI `Segment` Pydantic model.
class TranscribeSegment {
  TranscribeSegment({
    required this.speakerId,
    required this.speakerLabel,
    required this.text,
    required this.start,
    required this.end,
  });

  final int speakerId;
  final String speakerLabel;
  final String text;
  final double start; // seconds
  final double end; // seconds

  factory TranscribeSegment.fromJson(Map<String, dynamic> j) =>
      TranscribeSegment(
        speakerId: (j['speaker_id'] as num).toInt(),
        speakerLabel: j['speaker_label'] as String,
        text: j['text'] as String,
        start: (j['start'] as num).toDouble(),
        end: (j['end'] as num).toDouble(),
      );
}

/// Structured `/transcribe` response. Returned by [ApiService.transcribeDiarized].
/// The plain [ApiService.transcribe] method continues to return [String]
/// — preserving the existing call sites in [TranscriptionRouter] and
/// elsewhere — so this richer shape is opt-in.
class TranscribeResult {
  TranscribeResult({
    required this.text,
    required this.mode,
    this.segments,
    this.speakerCount,
    required this.diarizationUsed,
    this.fallbackReason,
    required this.provider,
    required this.modelVersion,
  });

  final String text;
  final String mode; // 'single' | 'diarized'
  final List<TranscribeSegment>? segments;
  final int? speakerCount;
  final bool diarizationUsed;
  final String? fallbackReason; // e.g. 'provider_unavailable', 'low_confidence'
  final String provider;
  final String modelVersion;

  /// Whether the user requested diarization but didn't get speaker
  /// labels — used by the recorder banner widget.
  bool get diarizationFellBack =>
      mode == 'diarized' && !diarizationUsed;
}

/// Wire-format session row returned by the `/sessions` endpoints.
class SessionDto {
  SessionDto({
    required this.id,
    required this.userId,
    required this.createdAt,
    required this.updatedAt,
    this.title,
    this.category,
    this.closedAt,
  });

  factory SessionDto.fromJson(Map<String, dynamic> j) => SessionDto(
        id: j['id'] as String,
        userId: j['user_id'] as String,
        createdAt: DateTime.parse(j['created_at'] as String),
        updatedAt: DateTime.parse(j['updated_at'] as String),
        title: j['title'] as String?,
        category: j['category'] as String?,
        closedAt: j['closed_at'] == null
            ? null
            : DateTime.parse(j['closed_at'] as String),
      );

  final String id;
  final String userId;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? title;
  final String? category;
  final DateTime? closedAt;
}

/// Returned by `POST /sessions` either on 201 (fresh) or 409 (existing).
class CreateSessionResult {
  CreateSessionResult(this.session, {required this.alreadyOpen});

  final SessionDto session;
  final bool alreadyOpen;
}

class ApiService {
  ApiService({String? baseUrl, http.Client? client, Duration? timeout})
      : _baseUrl = baseUrl ?? defaultBackendBaseUrl(),
        _client = client ?? http.Client(),
        _ownsClient = client == null,
        _timeout = timeout ?? kRequestTimeout;

  final String _baseUrl;
  final http.Client _client;
  final bool _ownsClient;
  final Duration _timeout;

  /// Uploads [audioFile] to `/transcribe` and returns the transcription text.
  /// `language` is an ISO-639-1 hint forwarded to Whisper. `null` or `'auto'`
  /// preserves auto-detect behavior. `accessToken` is required — the route
  /// is JWT-authenticated so per-user transcription caching is safe.
  /// Throws [ApiException] on any failure.
  Future<String> transcribe(
    File audioFile, {
    required String accessToken,
    String? language,
  }) async {
    final uri = Uri.parse('$_baseUrl$kTranscribeEndpoint');
    // Phase 2: recorder now produces WAV (PCM-16 mono 16 kHz) so VAD can
    // run on-device without needing an AAC decoder. Whisper accepts WAV.
    final mime = audioFile.path.toLowerCase().endsWith('.wav')
        ? MediaType('audio', 'wav')
        : MediaType('audio', 'mp4');
    final request = http.MultipartRequest('POST', uri)
      ..headers['Authorization'] = 'Bearer $accessToken'
      ..files.add(
        await http.MultipartFile.fromPath(
          'file',
          audioFile.path,
          contentType: mime,
        ),
      );
    if (language != null &&
        language.isNotEmpty &&
        language != kAutoLanguage) {
      request.fields['language'] = language;
    }

    final http.Response response;
    try {
      final streamed = await _client.send(request).timeout(_timeout);
      response = await http.Response.fromStream(streamed).timeout(_timeout);
    } on TimeoutException {
      throw ApiException(
        'Request timed out. Please check your connection and try again.',
        ApiErrorKind.timeout,
      );
    } on SocketException catch (e) {
      throw ApiException(
        'Could not reach the server. ${e.message}',
        ApiErrorKind.network,
      );
    } on http.ClientException catch (e) {
      throw ApiException(e.message, ApiErrorKind.network);
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _extractErrorMessage(response.body) ?? 'Server returned ${response.statusCode}',
        ApiErrorKind.server,
        statusCode: response.statusCode,
      );
    }

    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['text'] is! String) {
        throw const FormatException('Missing "text" field in response');
      }
      return decoded['text'] as String;
    } on FormatException catch (e) {
      throw ApiException(
        'Malformed response from server: ${e.message}',
        ApiErrorKind.badResponse,
        statusCode: response.statusCode,
      );
    }
  }

  /// Diarized variant of [transcribe]: posts `mode=diarized` and parses the
  /// structured response (text + segments + diagnostic flags). On the wire,
  /// `text` is always populated, so this method always returns a usable
  /// result even when diarization fell back — callers inspect
  /// [TranscribeResult.diarizationFellBack] to decide whether to render
  /// speaker-grouped UI or a flat transcript with a banner.
  ///
  /// The single-mode [transcribe] method is unchanged so the on-device
  /// router and other existing callers keep working.
  Future<TranscribeResult> transcribeDiarized(
    File audioFile, {
    required String accessToken,
    String? language,
  }) async {
    final uri = Uri.parse('$_baseUrl$kTranscribeEndpoint');
    final mime = audioFile.path.toLowerCase().endsWith('.wav')
        ? MediaType('audio', 'wav')
        : MediaType('audio', 'mp4');
    final request = http.MultipartRequest('POST', uri)
      ..headers['Authorization'] = 'Bearer $accessToken'
      ..files.add(
        await http.MultipartFile.fromPath(
          'file',
          audioFile.path,
          contentType: mime,
        ),
      )
      ..fields['mode'] = 'diarized';
    if (language != null &&
        language.isNotEmpty &&
        language != kAutoLanguage) {
      request.fields['language'] = language;
    }

    final http.Response response;
    try {
      final streamed = await _client.send(request).timeout(_timeout);
      response = await http.Response.fromStream(streamed).timeout(_timeout);
    } on TimeoutException {
      throw ApiException(
        'Request timed out. Please check your connection and try again.',
        ApiErrorKind.timeout,
      );
    } on SocketException catch (e) {
      throw ApiException(
        'Could not reach the server. ${e.message}',
        ApiErrorKind.network,
      );
    } on http.ClientException catch (e) {
      throw ApiException(e.message, ApiErrorKind.network);
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _extractErrorMessage(response.body) ??
            'Server returned ${response.statusCode}',
        ApiErrorKind.server,
        statusCode: response.statusCode,
      );
    }

    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['text'] is! String) {
        throw const FormatException('Missing "text" field in response');
      }
      final segmentsRaw = decoded['segments'];
      final segments = (segmentsRaw is List)
          ? segmentsRaw
              .map((e) =>
                  TranscribeSegment.fromJson((e as Map).cast<String, dynamic>()))
              .toList(growable: false)
          : null;
      return TranscribeResult(
        text: decoded['text'] as String,
        mode: (decoded['mode'] as String?) ?? 'single',
        segments: segments,
        speakerCount: (decoded['speaker_count'] as num?)?.toInt(),
        diarizationUsed: (decoded['diarization_used'] as bool?) ?? false,
        fallbackReason: decoded['fallback_reason'] as String?,
        provider: (decoded['provider'] as String?) ?? 'openai',
        modelVersion: (decoded['model_version'] as String?) ?? 'whisper-1',
      );
    } on FormatException catch (e) {
      throw ApiException(
        'Malformed response from server: ${e.message}',
        ApiErrorKind.badResponse,
        statusCode: response.statusCode,
      );
    }
  }

  /// Calls `/compose` to run text-side GPT operations on an existing
  /// transcription. At least one flag must be true; the response only
  /// contains fields for the flags that were requested.
  ///
  /// Throws [ApiException] on any failure; never returns null fields for
  /// requested flags unless the model itself produced empty output.
  Future<ComposeResult> compose({
    required String text,
    required String accessToken,
    bool wantTitle = false,
    bool wantRefined = false,
    String? languageHint,
  }) async {
    assert(wantTitle || wantRefined,
        'compose() requires at least one of wantTitle / wantRefined');

    final uri = Uri.parse('$_baseUrl$kComposeEndpoint');
    final http.Response response;
    try {
      final result = await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $accessToken',
            },
            body: jsonEncode({
              'text': text,
              'want_title': wantTitle,
              'want_refined': wantRefined,
              if (languageHint != null) 'language_hint': languageHint,
            }),
          )
          .timeout(_timeout);
      response = result;
    } on TimeoutException {
      throw ApiException(
        'Request timed out. Please check your connection and try again.',
        ApiErrorKind.timeout,
      );
    } on SocketException catch (e) {
      throw ApiException(
        'Could not reach the server. ${e.message}',
        ApiErrorKind.network,
      );
    } on http.ClientException catch (e) {
      throw ApiException(e.message, ApiErrorKind.network);
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _extractErrorMessage(response.body) ??
            'Server returned ${response.statusCode}',
        ApiErrorKind.server,
        statusCode: response.statusCode,
      );
    }

    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Expected JSON object in response');
      }
      return ComposeResult(
        title: decoded['title'] as String?,
        refined: decoded['refined'] as String?,
      );
    } on FormatException catch (e) {
      throw ApiException(
        'Malformed response from server: ${e.message}',
        ApiErrorKind.badResponse,
        statusCode: response.statusCode,
      );
    }
  }

  /// Creates a new open session for the current user. If the user already has
  /// an open session, the backend returns 409 with the existing record in the
  /// detail; we surface that as `alreadyOpen=true` so the caller can adopt it
  /// rather than fail.
  Future<CreateSessionResult> createSession({
    required String accessToken,
    String? category,
  }) async {
    final uri = Uri.parse('$_baseUrl$kSessionsEndpoint');
    final response = await _postJson(
      uri,
      accessToken: accessToken,
      body: {'category': category},
    );

    if (response.statusCode == 201) {
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      return CreateSessionResult(SessionDto.fromJson(decoded), alreadyOpen: false);
    }

    if (response.statusCode == 409) {
      final decoded = jsonDecode(response.body);
      // FastAPI nests our payload under `detail`.
      final detail = decoded is Map<String, dynamic> ? decoded['detail'] : null;
      if (detail is Map && detail['session'] is Map) {
        final existing = (detail['session'] as Map).cast<String, dynamic>();
        return CreateSessionResult(
          SessionDto.fromJson(existing),
          alreadyOpen: true,
        );
      }
      throw ApiException(
        'Session is open but server returned no record',
        ApiErrorKind.badResponse,
        statusCode: 409,
      );
    }

    throw ApiException(
      _extractErrorMessage(response.body) ??
          'Server returned ${response.statusCode}',
      ApiErrorKind.server,
      statusCode: response.statusCode,
    );
  }

  /// Closes the given session. Idempotent on the server — re-closing returns
  /// the existing record without regenerating the title.
  Future<SessionDto> closeSession({
    required String sessionId,
    required String accessToken,
  }) async {
    final uri =
        Uri.parse('$_baseUrl$kSessionsEndpoint/$sessionId/close');
    final response =
        await _postJson(uri, accessToken: accessToken, body: const {});
    _ensureOk(response);
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return SessionDto.fromJson(decoded);
  }

  /// Lists the user's sessions, newest first.
  Future<List<SessionDto>> listSessions({required String accessToken}) async {
    final uri = Uri.parse('$_baseUrl$kSessionsEndpoint');
    final response = await _getJson(uri, accessToken: accessToken);
    _ensureOk(response);
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final list = (decoded['sessions'] as List? ?? const []);
    return list
        .map((e) => SessionDto.fromJson((e as Map).cast<String, dynamic>()))
        .toList(growable: false);
  }

  /// Fetches one session and its transcriptions.
  Future<({SessionDto session, List<Map<String, dynamic>> transcriptions})>
      getSession({
    required String sessionId,
    required String accessToken,
  }) async {
    final uri = Uri.parse('$_baseUrl$kSessionsEndpoint/$sessionId');
    final response = await _getJson(uri, accessToken: accessToken);
    _ensureOk(response);
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final session = SessionDto.fromJson(
      (decoded['session'] as Map).cast<String, dynamic>(),
    );
    final transcriptions = (decoded['transcriptions'] as List? ?? const [])
        .map((e) => (e as Map).cast<String, dynamic>())
        .toList(growable: false);
    return (session: session, transcriptions: transcriptions);
  }

  /// Translate `text` into `targetLang` (ISO-639-1). Used by the per-sentence
  /// Translate buttons in the transcription detail screen.
  Future<String> translateText({
    required String text,
    required String targetLang,
    required String accessToken,
  }) async {
    final uri = Uri.parse('$_baseUrl$kTranslateEndpoint');
    final response = await _postJson(
      uri,
      accessToken: accessToken,
      body: {'text': text, 'target_lang': targetLang},
    );
    _ensureOk(response);
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final translated = decoded['translated'];
    if (translated is! String) {
      throw ApiException(
        'Malformed response: missing "translated" field',
        ApiErrorKind.badResponse,
        statusCode: response.statusCode,
      );
    }
    return translated;
  }

  // ---- shared HTTP helpers --------------------------------------------------

  Future<http.Response> _postJson(
    Uri uri, {
    required String accessToken,
    required Object body,
  }) async {
    try {
      return await _client
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $accessToken',
            },
            body: jsonEncode(body),
          )
          .timeout(_timeout);
    } on TimeoutException {
      throw ApiException('Request timed out.', ApiErrorKind.timeout);
    } on SocketException catch (e) {
      throw ApiException(
        'Could not reach the server. ${e.message}',
        ApiErrorKind.network,
      );
    } on http.ClientException catch (e) {
      throw ApiException(e.message, ApiErrorKind.network);
    }
  }

  Future<http.Response> _getJson(
    Uri uri, {
    required String accessToken,
  }) async {
    try {
      return await _client.get(
        uri,
        headers: {'Authorization': 'Bearer $accessToken'},
      ).timeout(_timeout);
    } on TimeoutException {
      throw ApiException('Request timed out.', ApiErrorKind.timeout);
    } on SocketException catch (e) {
      throw ApiException(
        'Could not reach the server. ${e.message}',
        ApiErrorKind.network,
      );
    } on http.ClientException catch (e) {
      throw ApiException(e.message, ApiErrorKind.network);
    }
  }

  void _ensureOk(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        _extractErrorMessage(response.body) ??
            'Server returned ${response.statusCode}',
        ApiErrorKind.server,
        statusCode: response.statusCode,
      );
    }
  }

  String? _extractErrorMessage(String body) {
    if (body.isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['detail'] is String) {
        return decoded['detail'] as String;
      }
    } catch (_) {}
    return body;
  }

  void dispose() {
    if (_ownsClient) _client.close();
  }
}
