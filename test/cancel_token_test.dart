import 'dart:async';

import 'package:audiopulse_flutter/models/search_engine_response.dart';
import 'package:audiopulse_flutter/providers/search_controller.dart';
import 'package:audiopulse_flutter/services/network/cancel_token.dart';
import 'package:audiopulse_flutter/services/network/network_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class _CapturingClient extends http.BaseClient {
  http.BaseRequest? lastRequest;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    lastRequest = request;
    return http.StreamedResponse(Stream.value('{"ok":true}'.codeUnits), 200);
  }
}

void main() {
  test('CancelToken triggers abortTrigger once and throws RequestCancelledException', () async {
    final token = CancelToken();
    var completed = false;
    unawaited(token.trigger.then((_) => completed = true));

    expect(token.isCancelled, isFalse);
    token.throwIfCancelled();

    token.cancel();
    token.cancel(); // idempotent
    await Future<void>.delayed(Duration.zero);

    expect(token.isCancelled, isTrue);
    expect(completed, isTrue);
    expect(() => token.throwIfCancelled(), throwsA(isA<RequestCancelledException>()));
  });

  test('NetworkGuard.postAbortable passes AbortableRequest when CancelToken is provided', () async {
    final token = CancelToken();
    final client = _CapturingClient();

    final response = await NetworkGuard.postAbortable(
      client,
      Uri.parse('https://example.com/test'),
      body: '{}',
      cancelToken: token,
    );

    expect(response.statusCode, 200);
    expect(client.lastRequest, isA<http.AbortableRequest>());
    expect((client.lastRequest! as http.AbortableRequest).abortTrigger, same(token.trigger));
  });

  test('NetworkGuard.retryWithBackoff stops immediately on cancellation', () async {
    final token = CancelToken();
    var attempts = 0;

    await expectLater(
      () => NetworkGuard.retryWithBackoff<void>(
        cancelToken: token,
        maxAttempts: 3,
        operation: () async {
          attempts++;
          token.cancel();
          throw TimeoutException('simulated');
        },
      ),
      throwsA(isA<RequestCancelledException>()),
    );
    expect(attempts, 1);
  });

  test('SearchController.cancelActiveSearch drops stale loading state immediately', () async {
    final completer = Completer<SearchEngineResponse>();
    final controller = SearchController(
      searchOperation: (_) => completer.future,
    );

    final future = controller.search('daft punk');
    expect(controller.status, SearchStatus.loading);

    controller.cancelActiveSearch();
    expect(controller.status, SearchStatus.idle);

    completer.complete(SearchEngineResponse.empty());
    await future;
    expect(controller.status, SearchStatus.idle);
  });
}
