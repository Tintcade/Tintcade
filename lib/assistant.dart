import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'config.dart';
import 'platform.dart' show PlatformExceptionText;

/// Where questions from the overlay go. All of them speak the chat completions
/// format, which most AI services and local servers offer.
typedef AssistantService = ({
  String id,
  String name,
  String address,
  String model,
  String keyUrl,
});

const assistantServices = <AssistantService>[
  (
    id: 'gemini',
    name: 'Gemini',
    address: 'https://generativelanguage.googleapis.com/v1beta/openai',
    model: 'gemini-flash-latest',
    keyUrl: 'https://aistudio.google.com/apikey',
  ),
  (
    id: 'ollama',
    name: 'Ollama',
    address: 'http://localhost:11434/v1',
    model: 'qwen3-vl:8b',
    keyUrl: '',
  ),
  (id: 'other', name: 'Other', address: '', model: '', keyUrl: ''),
];

/// Everything needed to ask, or null while something is missing.
typedef AssistantTarget = ({String name, Uri url, String model, String key});

AssistantTarget? assistantTarget(AssistantConfig config) {
  final service =
      assistantServices.where((item) => item.id == config.service).firstOrNull;
  if (service == null) return null;
  final own = service.id == 'other';
  final address = (own ? config.address : service.address)
      .trim()
      .replaceFirst(RegExp(r'/+$'), '');
  final model = config.model.trim().isEmpty ? service.model : config.model.trim();
  final key = config.key.trim();
  final url = Uri.tryParse(
    address.endsWith('/chat/completions') ? address : '$address/chat/completions',
  );
  if (url == null ||
      url.host.isEmpty ||
      model.isEmpty ||
      service.id == 'gemini' && key.isEmpty) {
    return null;
  }
  // The key and the picture are not for everyone on the way.
  if (url.scheme != 'https' && !(url.scheme == 'http' && _isNear(url.host))) {
    return null;
  }
  return (name: own ? url.host : service.name, url: url, model: model, key: key);
}

/// This computer or one in the same network.
bool _isNear(String host) {
  if (host == 'localhost' || host.endsWith('.local')) return true;
  final address = InternetAddress.tryParse(host);
  if (address == null) return false;
  if (address.isLoopback || address.isLinkLocal) return true;
  final bytes = address.rawAddress;
  return bytes.length == 4 &&
      (bytes[0] == 10 ||
          bytes[0] == 192 && bytes[1] == 168 ||
          bytes[0] == 172 && bytes[1] >= 16 && bytes[1] < 32);
}

typedef _Turn = ({String question, List<int>? picture, String answer});

/// One conversation about a game.
class Assistant {
  Assistant(this.game);

  final String game;
  final _turns = <_Turn>[];

  /// Goes up when the user starts over, so that late answers are dropped.
  int _conversation = 0;

  static const _remembered = 6;

  void clear() {
    _turns.clear();
    _conversation++;
  }

  /// The answer, or null when the user started over meanwhile.
  Future<String?> ask(
    AssistantTarget target,
    String question, {
    List<int>? picture,
  }) async {
    final conversation = _conversation;
    final answer = await _send(target, question, picture);
    if (conversation != _conversation) return null;
    _turns.add((question: question, picture: picture, answer: answer));
    if (_turns.length > _remembered) _turns.removeAt(0);
    return answer;
  }

  Map<String, dynamic> _message(String question, List<int>? picture) => {
        'role': 'user',
        'content': picture == null
            ? question
            : [
                {'type': 'text', 'text': question},
                {
                  'type': 'image_url',
                  'image_url': {
                    'url': 'data:image/jpeg;base64,${base64Encode(picture)}',
                  },
                },
              ],
      };

  Future<String> _send(
    AssistantTarget target,
    String question,
    List<int>? picture,
  ) async {
    // Only the newest picture goes along again; they are large.
    final shown = picture == null
        ? _turns.lastIndexWhere((turn) => turn.picture != null)
        : -1;
    final body = jsonEncode({
      'model': target.model,
      'stream': false,
      'messages': [
        {
          'role': 'system',
          'content': 'The user is playing "$game" and asks you from an overlay on '
              'top of the game. Pictures show the game right now. Answer in the '
              'language of the question, in a few short sentences of plain text '
              'without Markdown. Say so when you are not sure, and do not give '
              'away more of the story than was asked for.',
        },
        for (final (index, turn) in _turns.indexed) ...[
          _message(turn.question, index == shown ? turn.picture : null),
          {'role': 'assistant', 'content': turn.answer},
        ],
        _message(question, picture),
      ],
    });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(target.url);
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set('User-Agent', 'Tintcade/0.1');
      if (target.key.isNotEmpty) {
        request.headers.set('Authorization', 'Bearer ${target.key}');
      }
      request.add(utf8.encode(body));
      // A model on this computer can take long to start.
      final response = await request.close().timeout(const Duration(minutes: 3));
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(minutes: 3));
      return parseAssistantAnswer(response.statusCode, text, target);
    } on PlatformExceptionText {
      rethrow;
    } on TimeoutException {
      throw PlatformExceptionText('${target.name} took too long to answer.');
    } on Exception {
      throw PlatformExceptionText('Could not reach ${target.name}.');
    } finally {
      client.close(force: true);
    }
  }
}

String parseAssistantAnswer(int status, String body, AssistantTarget target) {
  Object? data;
  try {
    data = jsonDecode(body);
  } on FormatException {
    // Told by the status below.
  }
  // Gemini puts its errors into a list.
  if (data case [final Object? first, ...]) data = first;
  if (status == 200) {
    if (data case {'choices': [{'message': {'content': final String text}}, ...]}) {
      final answer = _plain(text);
      if (answer.isNotEmpty) return answer;
    }
    throw PlatformExceptionText('${target.name} gave no answer.');
  }
  final reason = switch (data) {
    {'error': {'message': final String text}} => text,
    {'error': final String text} => text,
    _ => '',
  };
  throw PlatformExceptionText(switch (status) {
    401 || 403 => '${target.name} did not accept the key.',
    400 when reason.toLowerCase().contains('api key') =>
      '${target.name} did not accept the key.',
    404 => '${target.name} has no model called ${target.model}.',
    429 => 'The limit of ${target.name} is reached. Try again later.',
    _ when reason.isNotEmpty =>
      reason.length > 200 ? '${reason.substring(0, 200)}…' : reason,
    _ => '${target.name} could not answer (error $status).',
  });
}

/// Some models think aloud or use Markdown whatever they are told.
String _plain(String text) => text
    .replaceAll(RegExp(r'<think>.*?</think>', dotAll: true), '')
    .replaceAll(RegExp(r'^#+\s*', multiLine: true), '')
    .replaceAllMapped(RegExp(r'\*\*(.+?)\*\*'), (match) => match[1]!)
    .replaceAll(RegExp(r'^\s*[*-]\s+', multiLine: true), '• ')
    .trim();
