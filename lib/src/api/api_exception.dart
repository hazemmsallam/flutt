/// Error carrying the API's user-facing message (backend returns `{ "message": ... }`).
class ApiException implements Exception {
  ApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;
  @override
  String toString() => message;
}
