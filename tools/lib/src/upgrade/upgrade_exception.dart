/// Raised for a failure the caller should report as-is rather than interpret.
class UpgradeException implements Exception {
  UpgradeException(this.message);
  final String message;
  @override
  String toString() => message;
}
