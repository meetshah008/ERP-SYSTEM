import 'package:flutter/widgets.dart';

/// Common country dial codes and helpers for phone number + DOB/age handling.
const List<({String code, String shortLabel})> kPhoneCountryCodes = [
  (code: '+91', shortLabel: 'IN +91'),
  (code: '+1', shortLabel: 'US +1'),
  (code: '+44', shortLabel: 'UK +44'),
  (code: '+971', shortLabel: 'AE +971'),
  (code: '+65', shortLabel: 'SG +65'),
  (code: '+61', shortLabel: 'AU +61'),
  (code: '+49', shortLabel: 'DE +49'),
  (code: '+81', shortLabel: 'JP +81'),
  (code: '+966', shortLabel: 'SA +966'),
  (code: '+974', shortLabel: 'QA +974'),
  (code: '+92', shortLabel: 'PK +92'),
  (code: '+880', shortLabel: 'BD +880'),
  (code: '+977', shortLabel: 'NP +977'),
  (code: '+94', shortLabel: 'LK +94'),
];

const Map<String, ({int min, int max})> kCountryPhoneLengths = {
  '+91': (min: 10, max: 10),  // India
  '+1': (min: 10, max: 10),   // USA / Canada
  '+44': (min: 10, max: 10),  // UK
  '+971': (min: 9, max: 9),   // UAE
  '+966': (min: 9, max: 9),   // Saudi Arabia
  '+61': (min: 9, max: 9),    // Australia
  '+65': (min: 8, max: 8),    // Singapore
  '+49': (min: 10, max: 11),  // Germany
  '+81': (min: 10, max: 10),  // Japan
  '+86': (min: 11, max: 11),  // China
  '+92': (min: 10, max: 10),  // Pakistan
  '+880': (min: 10, max: 10), // Bangladesh
  '+977': (min: 10, max: 10), // Nepal
  '+974': (min: 8, max: 8),   // Qatar
  '+94': (min: 9, max: 9),    // Sri Lanka
};

({int min, int max}) phoneDigitRangeForCountry(String countryCode) =>
    kCountryPhoneLengths[countryCode] ?? (min: 7, max: 15);

bool isValidPhoneForCountry(String raw, String countryCode) {
  final digits = raw.trim();
  final range = phoneDigitRangeForCountry(countryCode);
  return RegExp('^\\d{${range.min},${range.max}}\$').hasMatch(digits);
}

String phoneLengthErrorMessage(String countryCode) {
  final range = phoneDigitRangeForCountry(countryCode);
  if (range.min == range.max) {
    return 'Enter a valid ${range.max}-digit phone number for $countryCode';
  }
  return 'Enter a valid ${range.min}–${range.max} digit phone number for $countryCode';
}

void clampPhoneControllerToCountry(
  TextEditingController controller,
  String countryCode,
) {
  final maxLen = phoneDigitRangeForCountry(countryCode).max;
  if (controller.text.length > maxLen) {
    controller.text = controller.text.substring(0, maxLen);
    controller.selection = TextSelection.fromPosition(
      TextPosition(offset: maxLen),
    );
  }
}

/// Splits a stored phone string (e.g. "+91 9876543210" or "9876543210") into
/// a matching country code from [kPhoneCountryCodes] and the remaining digits.
({String code, String number}) splitPhoneWithCountryCode(String? raw) {
  final trimmed = (raw ?? '').trim();
  if (trimmed.isEmpty) {
    return (code: '+91', number: '');
  }
  final sorted = [...kPhoneCountryCodes]
    ..sort((a, b) => b.code.length.compareTo(a.code.length));
  for (final entry in sorted) {
    if (trimmed.startsWith(entry.code)) {
      final rest = trimmed.substring(entry.code.length).replaceAll(RegExp(r'\D'), '');
      return (code: entry.code, number: rest);
    }
  }
  return (code: '+91', number: trimmed.replaceAll(RegExp(r'\D'), ''));
}

/// Computes exact age in completed years from [dob].
int calculateAgeFromDob(DateTime dob) {
  final now = DateTime.now();
  int age = now.year - dob.year;
  if (now.month < dob.month || (now.month == dob.month && now.day < dob.day)) {
    age--;
  }
  return age < 0 ? 0 : age;
}
