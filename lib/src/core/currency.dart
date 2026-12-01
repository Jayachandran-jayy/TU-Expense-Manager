/// A shared registry of currencies so SMS parsing, display, and PII
/// sanitization agree on currency spellings.
library;

/// Currency metadata for SMS parsing and display.
class CurrencyProfile {
  const CurrencyProfile({
    required this.code,
    required this.symbol,
    required this.spellings,
    required this.displayDecimals,
    required this.locale,
    required this.country,
  });

  final String code;
  final String symbol;
  final List<String> spellings;

  /// Decimal places for formatting only. Parsing always accepts up to two.
  final int displayDecimals;

  final String locale;
  final String? country;

  static final _spellingPatterns = <String, String>{};

  /// Escaped regex alternatives for this currency, longest spelling first.
  String get spellingPattern =>
      _spellingPatterns.putIfAbsent(code, () => _buildPattern(spellings));

  /// Escaped regex alternatives across all profiles, longest spelling first.
  static final String allSpellingsPattern = _buildPattern(
    all.expand((profile) => profile.spellings),
  );

  static String _buildPattern(Iterable<String> spellings) =>
      (spellings.toList()..sort((a, b) => b.length.compareTo(a.length)))
          .map(RegExp.escape)
          .join('|');

  static const List<CurrencyProfile> all = [
    CurrencyProfile(
      code: 'INR',
      symbol: '₹',
      spellings: ['INR', 'Rs', 'Rs.', '₹'],
      displayDecimals: 2,
      locale: 'en_IN',
      country: 'IN',
    ),
    CurrencyProfile(
      code: 'RWF',
      symbol: 'RWF',
      spellings: ['RWF', 'Rwf', 'FRW', 'Frw', 'RF'],
      displayDecimals: 0,
      locale: 'en',
      country: 'RW',
    ),
    CurrencyProfile(
      code: 'KES',
      symbol: 'KSh',
      spellings: ['KES', 'KSh', 'Ksh'],
      displayDecimals: 2,
      locale: 'en',
      country: 'KE',
    ),
    CurrencyProfile(
      code: 'UGX',
      symbol: 'USh',
      spellings: ['UGX', 'USh', 'Ush'],
      displayDecimals: 0,
      locale: 'en',
      country: 'UG',
    ),
    CurrencyProfile(
      code: 'TZS',
      symbol: 'TSh',
      spellings: ['TZS', 'TSh', 'Tsh'],
      displayDecimals: 2,
      locale: 'en',
      country: 'TZ',
    ),
    CurrencyProfile(
      code: 'NGN',
      symbol: '₦',
      spellings: ['NGN', '₦'],
      displayDecimals: 2,
      locale: 'en',
      country: 'NG',
    ),
    CurrencyProfile(
      code: 'ZAR',
      symbol: 'R',
      spellings: ['ZAR', 'R'],
      displayDecimals: 2,
      locale: 'en_ZA',
      country: 'ZA',
    ),
    CurrencyProfile(
      code: 'USD',
      symbol: r'$',
      spellings: ['USD', r'US$', r'$'],
      displayDecimals: 2,
      locale: 'en_US',
      country: 'US',
    ),
    CurrencyProfile(
      code: 'EUR',
      symbol: '€',
      spellings: ['EUR', '€'],
      displayDecimals: 2,
      locale: 'en',
      country: null,
    ),
    CurrencyProfile(
      code: 'GBP',
      symbol: '£',
      spellings: ['GBP', '£'],
      displayDecimals: 2,
      locale: 'en_GB',
      country: 'GB',
    ),
  ];

  static CurrencyProfile? byCode(String code) {
    final normalized = code.toUpperCase();
    for (final profile in all) {
      if (profile.code == normalized) return profile;
    }
    return null;
  }

  static CurrencyProfile? byCountry(String country) {
    final normalized = country.toUpperCase();
    for (final profile in all) {
      if (profile.country == normalized) return profile;
    }
    return null;
  }

  static CurrencyProfile? bySpelling(String text) {
    final normalized = text.trim().toLowerCase();
    for (final profile in all) {
      for (final spelling in profile.spellings) {
        if (spelling.toLowerCase() == normalized) return profile;
      }
    }
    return null;
  }
}
