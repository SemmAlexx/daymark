import 'dart:convert';
import 'package:http/http.dart' as http;
import 'repository.dart';

Uri referenceEndpoint(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null ||
      uri.scheme != 'http' ||
      !['10.0.2.2', '127.0.0.1', 'localhost'].contains(uri.host) ||
      !uri.hasPort ||
      uri.port < 1024 ||
      uri.port > 65535 ||
      uri.userInfo.isNotEmpty ||
      !['', '/'].contains(uri.path) ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException(
      'Use an owned local reference URL, for example http://10.0.2.2:8960.',
    );
  }
  return uri.replace(path: '');
}

class ReportSync {
  final DaymarkRepository repository;
  final http.Client client;
  Uri? endpoint;
  String? _token;
  bool running = false;
  String? serverId;
  ReportSync(this.repository, {http.Client? client})
    : client = client ?? http.Client();
  bool get connected => endpoint != null && _token != null;
  Future<http.Response> request(
    String method,
    String path, {
    Object? body,
  }) async {
    final request = http.Request(method, endpoint!.replace(path: path));
    request.followRedirects = false;
    request.headers.addAll({
      'Authorization': 'Bearer $_token',
      'Content-Type': 'application/json',
    });
    if (body != null) request.body = jsonEncode(body);
    final stream = await client
        .send(request)
        .timeout(const Duration(seconds: 5));
    final bytes = <int>[];
    await for (final chunk in stream.stream.timeout(
      const Duration(seconds: 5),
    )) {
      bytes.addAll(chunk);
      if (bytes.length > 65536) {
        throw StateError('Reference response exceeds 64 KiB.');
      }
    }
    return http.Response.bytes(
      bytes,
      stream.statusCode,
      headers: stream.headers,
    );
  }

  Future<void> connect(String url, String token) async {
    if (repository.readOnly) {
      throw StateError('Recorded viewer cannot connect.');
    }
    if (await repository.offline()) {
      throw StateError('Turn Work offline off before pairing.');
    }
    if (running) throw StateError('Wait for the current sync.');
    final uri = referenceEndpoint(url);
    if (token.trim().length < 20 || token.length > 200) {
      throw const FormatException(
        'Enter the pairing token shown by your local reference server.',
      );
    }
    endpoint = uri;
    _token = token.trim();
    try {
      final response = await request('GET', '/v1/ping');
      final body = jsonDecode(response.body);
      if (response.statusCode != 200 ||
          body['contract'] != 'daymark-reference-v1' ||
          body['serverId'] is! String) {
        throw StateError('Pairing failed. Check the local server and token.');
      }
      serverId = body['serverId'] as String;
    } catch (_) {
      disconnect();
      rethrow;
    }
  }

  void disconnect() {
    endpoint = null;
    _token = null;
    serverId = null;
  }

  Future<int> sync() async {
    if (repository.readOnly) throw StateError('Recorded viewer cannot sync.');
    if (await repository.offline()) {
      throw StateError(
        'Work offline is on. Turn it off when you are ready to sync.',
      );
    }
    if (!connected) {
      throw StateError('Pair your owned local reference API first.');
    }
    if (running) throw StateError('A sync is already running.');
    running = true;
    var sent = 0;
    try {
      for (final report
          in (await repository.reports())
              .where((r) => r.state == 'pending')
              .take(10)) {
        try {
          var response = await request('GET', '/v1/receipts/${report.id}');
          if (response.statusCode == 404) {
            await repository.attempted(report.id);
            response = await request(
              'PUT',
              '/v1/reports/${report.id}',
              body: {'payload': report.payload, 'sha256': report.hash},
            );
          }
          if (response.statusCode != 200) {
            throw StateError(
              response.statusCode == 401
                  ? 'Pairing expired or token was refused.'
                  : 'Reference did not acknowledge this report (HTTP ${response.statusCode}). It stays on this device.',
            );
          }
          final receipt = jsonDecode(response.body) as Map<String, dynamic>;
          if (receipt['serverId'] != serverId) {
            throw StateError(
              'Reference identity changed. Reconnect before syncing.',
            );
          }
          await repository.acknowledge(report, receipt);
          sent++;
        } catch (_) {
          await repository.syncError(
            report,
            'No verified receipt. The immutable report stays queued; the next sync checks its existing receipt first.',
          );
          break;
        }
      }
    } finally {
      running = false;
    }
    return sent;
  }

  void dispose() {
    client.close();
  }
}
