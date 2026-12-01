/// How money and timestamps are spelled, wherever they are shown.
library;

import 'package:intl/intl.dart';

import '../core/currency.dart';
import 'currency_controller.dart';

String _displaySymbol(CurrencyProfile p) =>
    p.symbol == p.code ? '${p.symbol} ' : p.symbol;

/// Money in the app's active display currency.
///
/// A function rather than a shared instance: `NumberFormat` is mutable, so one
/// instance handed to several screens is a shared object any of them could
/// reconfigure for all the others.
NumberFormat appMoneyFormat({int? decimalDigits}) {
  final profile = CurrencyController.instance.profile;
  return NumberFormat.currency(
    locale: profile.locale,
    symbol: _displaySymbol(profile),
    decimalDigits: decimalDigits ?? profile.displayDecimals,
  );
}

/// Short money in the active currency, using k and L for INR.
String appCompactMoney(double value) {
  final profile = CurrencyController.instance.profile;
  if (profile.code == 'INR') {
    if (value >= 100000) {
      return '₹${(value / 100000).toStringAsFixed(1)}L';
    } else if (value >= 1000) {
      return '₹${(value / 1000).toStringAsFixed(1)}k';
    }
    return '₹${value.toStringAsFixed(0)}';
  }

  return NumberFormat.compactCurrency(
    locale: profile.locale,
    symbol: _displaySymbol(profile),
    decimalDigits: 0,
  ).format(value);
}

/// A transaction's timestamp, as the tiles show it.
DateFormat appDateFormat() => DateFormat('dd MMM yyyy · h:mm a');
