import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ticketing_mobile/src/api/api_client.dart';

void main() {
  for (final code in [200, 501]) {
    test('HTML response $code raises a readable API error', () async {
      final api = ApiClient(
          client:
              MockClient((_) async => http.Response('<!DOCTYPE HTML>', code)));
      addTearDown(api.close);
      await expectLater(
          api.availableEvents(),
          throwsA(
              isA<ApiException>().having((e) => e.statusCode, 'status', code)));
    });
  }
  test('preview denial preserves the server message', () async {
    final api = ApiClient(
        client: MockClient(
            (_) async => http.Response('{"message":"Preview only"}', 403)));
    addTearDown(api.close);
    await expectLater(
        api.availableEvents(),
        throwsA(isA<ApiException>()
            .having((e) => e.message, 'message', 'Preview only')));
  });
}
