/// A currency that a list can have.
typedef Currency = ({String code, String name, String sign, Set<String> used});

/// Those that the app offers. A list can have any other one from a newer app.
const currencies = <Currency>[
  (code: 'AUD', name: 'Australian dollar', sign: r'A$', used: {'AU'}),
  (code: 'BRL', name: 'Brazilian real', sign: r'R$', used: {'BR'}),
  (code: 'GBP', name: 'British pound', sign: '£', used: {'GB'}),
  (code: 'CAD', name: 'Canadian dollar', sign: r'CA$', used: {'CA'}),
  (code: 'CNY', name: 'Chinese yuan', sign: 'CN¥', used: {'CN'}),
  (code: 'CZK', name: 'Czech koruna', sign: 'CZK ', used: {'CZ'}),
  (code: 'DKK', name: 'Danish krone', sign: 'DKK ', used: {'DK'}),
  (
    code: 'EUR',
    name: 'Euro',
    sign: '€',
    used: {
      ...{'AT', 'BE', 'CY', 'DE', 'EE', 'ES', 'FI', 'FR', 'GR', 'HR', 'IE'},
      ...{'IT', 'LT', 'LU', 'LV', 'MT', 'NL', 'PT', 'SI', 'SK'},
    },
  ),
  (code: 'HUF', name: 'Hungarian forint', sign: 'HUF ', used: {'HU'}),
  (code: 'INR', name: 'Indian rupee', sign: '₹', used: {'IN'}),
  (code: 'JPY', name: 'Japanese yen', sign: '¥', used: {'JP'}),
  (code: 'MXN', name: 'Mexican peso', sign: r'MX$', used: {'MX'}),
  (code: 'NZD', name: 'New Zealand dollar', sign: r'NZ$', used: {'NZ'}),
  (code: 'NOK', name: 'Norwegian krone', sign: 'NOK ', used: {'NO'}),
  (code: 'PLN', name: 'Polish złoty', sign: 'PLN ', used: {'PL'}),
  (code: 'RON', name: 'Romanian leu', sign: 'RON ', used: {'RO'}),
  (code: 'ZAR', name: 'South African rand', sign: 'ZAR ', used: {'ZA'}),
  (code: 'KRW', name: 'South Korean won', sign: '₩', used: {'KR'}),
  (code: 'SEK', name: 'Swedish krona', sign: 'SEK ', used: {'SE'}),
  (code: 'CHF', name: 'Swiss franc', sign: 'CHF ', used: {'CH', 'LI'}),
  (code: 'TRY', name: 'Turkish lira', sign: '₺', used: {'TR'}),
  (code: 'UAH', name: 'Ukrainian hryvnia', sign: '₴', used: {'UA'}),
  (code: 'USD', name: 'US dollar', sign: r'$', used: {'US'}),
];

/// The currency to suggest to someone in [country].
String currencyOf(String? country) =>
    currencies.where((one) => one.used.contains(country)).firstOrNull?.code ??
    'EUR';

/// How its name stands in a sentence. Only "euro" has no capital letter.
String currencyInWords(String code) =>
    switch (currencies.where((one) => one.code == code).firstOrNull?.name) {
      'Euro' => 'euro',
      final name? => name,
      null => code,
    };

/// What stands in front of an amount.
String signOf(String code) =>
    currencies.where((one) => one.code == code).firstOrNull?.sign ?? '$code ';

const _whole = {
  ...{'BIF', 'CLP', 'DJF', 'GNF', 'ISK', 'JPY', 'KMF', 'KRW', 'PYG', 'RWF'},
  ...{'UGX', 'VND', 'VUV', 'XAF', 'XOF', 'XPF'},
};
const _thousandths = {'BHD', 'IQD', 'JOD', 'KWD', 'LYD', 'OMR', 'TND'};

/// How many digits stand behind the dot.
int digitsOf(String code) => _whole.contains(code)
    ? 0
    : _thousandths.contains(code)
    ? 3
    : 2;

/// The most that one cost can be, in the smallest unit.
const mostMoney = 1000000000;

/// An amount in the smallest unit, without its currency, as someone would type it.
String plainMoney(int amount, String code) {
  final digits = digitsOf(code);
  if (digits == 0) return '$amount';
  final text = '$amount'.padLeft(digits + 1, '0');
  final at = text.length - digits;
  return '${text.substring(0, at)}.${text.substring(at)}';
}

/// An amount in the smallest unit, such as "€1,234.50". Whoever owes it is said in words, so
/// there is never a minus.
String money(int amount, String code) {
  final [whole, ...rest] = plainMoney(amount.abs(), code).split('.');
  final grouped = whole.replaceAllMapped(
    RegExp(r'\d(?=(\d{3})+$)'),
    (digit) => '${digit[0]},',
  );
  return '${signOf(code)}${[grouped, ...rest].join('.')}';
}

/// What someone typed, in the smallest unit. A comma counts as a dot. Null for anything that
/// could mean two amounts, such as "1.000".
int? readMoney(String typed, String code) {
  final digits = digitsOf(code);
  final found = RegExp(r'^(\d{1,10})(?:[.,](\d+))?$').firstMatch(typed.trim());
  if (found == null) return null;
  final part = found[2] ?? '';
  if (part.length > digits) return null;
  return int.parse('${found[1]}${part.padRight(digits, '0')}');
}
