/// Shared email validation requiring an exact @gmail.com address.
final RegExp _strictGmailRegex = RegExp(
  r'^[a-zA-Z0-9._%+\-]+@gmail\.com$',
  caseSensitive: false,
);

/// Validates that the email is properly formatted and ends with @gmail.com.
String? validateOfficialEmail(
  String? raw, {
  bool allowEmpty = false,
  String requiredMessage = 'Official email is required',
}) {
  final val = (raw ?? '').trim();
  if (val.isEmpty) {
    return allowEmpty ? null : requiredMessage;
  }
  if (val.contains('..') || !val.contains('@')) {
    return 'Enter a valid Gmail address (e.g. name@gmail.com)';
  }
  if (!_strictGmailRegex.hasMatch(val)) {
    return 'Only @gmail.com email addresses are allowed';
  }
  return null;
}
