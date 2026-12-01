/// Turning a bank SMS body into a transaction.
///
/// Pure Dart. Tries phrase rules and regex templates in order for the active
/// country. The first successful match wins.
library;

import 'amount.dart';
import 'currency.dart';
import 'sms_pack.dart';

/// A real YES Bank credit card alert, used to prefill the manual-entry dialog
/// so the whole pipeline can be exercised without SMS permission.
const String kSampleSms =
    'INR 204.00 spent on YES BANK Card X2858 @UPI_GEORGE EGG CENTRE '
    '13-08-2026 09:21:35 am. Avl Lmt INR 281,496.08. '
    'SMS BLKCC 2858 to 9840909000 if not you';


/// Which way the money moved. Derived from *which rule or template matched*, never
/// from scanning the body for words like "credit" — `PZCREDIT9772829` is a real
/// merchant name that appears in a message beginning "Spent Rs.39791.72", and a
/// keyword scan would book it as income.
enum TxnDirection { debit, credit }

enum TxnKind {
  expense('expense'),
  transferOut('transfer_out'),
  transferIn('transfer_in');

  const TxnKind(this.id);

  final String id;
}

enum SmsClass { parsed, ignored, unknown }

/// One transaction pulled out of an SMS body, before it touches the database.
class ParsedSms {
  const ParsedSms({
    required this.amount,
    required this.paymentType,
    required this.merchant,
    required this.date,
    required this.direction,
    this.reference = '',
    this.templateId = '',
    this.hasExplicitTime = true,
    this.currency,
    this.fee,
    this.kind = TxnKind.expense,
    this.echo = false,
  });

  final double amount;
  final String paymentType;
  final String merchant;
  final DateTime date;
  final TxnDirection direction;
  final TxnKind kind;
  final bool echo;

  /// UPI Ref / UTR / Refno when the message carries one, otherwise ''. Part of
  /// the dedupe key, because two same-day payments of the same amount to the
  /// same payee are otherwise indistinguishable (UPI alerts have no clock time).
  final String reference;

  /// Id of the [PackRule] or [SmsTemplate] that matched. Diagnostic only.
  final String templateId;

  /// True when the SMS spelled out an explicit clock time (e.g. HH:mm:ss); false
  /// when only a calendar date was present and time was defaulted/borrowed.
  final bool hasExplicitTime;

  /// The currency code named in the message. Null when the template has no
  /// `{currency}` capture, as with India's Dart templates. In that case the
  /// message is taken to be in the app currency.
  final String? currency;

  /// The charges named for this transaction, in the message currency.
  /// Null when the template captures no charges. Any `{fee_extra}` is added
  /// to the total.
  final double? fee;

  bool get isCredit => direction == TxnDirection.credit;

  @override
  String toString() => 'ParsedSms($amount, $paymentType, $merchant, '
      '${date.toIso8601String()}, ${direction.name}, $reference, $templateId, hasExplicitTime: $hasExplicitTime)';
}

/// One recognised message shape. Every pattern is anchored end to end and uses
/// named groups, so the amount can only ever be captured from its position in
/// the sentence — the trailing "Avl Lmt", "Avl Limit" and "Bal" figures are
/// outside the capture and cannot be picked up by accident.
class SmsTemplate {
  const SmsTemplate({
    required this.id,
    required this.direction,
    required this.pattern,
  });

  final String id;

  /// The single source of truth for spend-vs-receive.
  final TxnDirection direction;

  /// Named groups: `amount`, `merchant`, and optional `instrument`, `date`,
  /// `ref`, `currency`, and `fee`.
  final RegExp pattern;
}

// --- Shared pattern fragments ---------------------------------------------

/// Currency prefix. `Rs.122.02` (no space), `Rs. 500.00`, `INR 204.00`, `₹53`.
const String _cur = r'(?:INR|Rs\.?|₹)\s*';

/// `122.02`, `39791.72`, `3,99,614.00` (Indian grouping), `150.0`, `500`.
const String _amt = r'(?<amount>[\d,]+(?:\.\d{1,2})?)';

// India's SMS templates are INR-only.
final CurrencyProfile _inr = CurrencyProfile.byCode('INR')!;

/// Standard English month names (full or abbreviated 3/4-letter).
const String _monthPattern =
    r'(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)';

const String _offsetPattern = r'[+-]\d{2}:\d{2}';
const String _zone = r'(?:\s*CAT\b)?'; // \s*: the am/pm \s* before it already ate the space

/// Every date shape seen across issuers, longest first so a shape carrying a
/// time is never truncated to its bare date by an earlier alternative.
/// `_parseDate` reports whether the match actually included a clock time.
const String _date = r'(?<date>'
    r'\d{4}[-/.]\d{2}[-/.]\d{2}(?:[:\sT]+(?:at\s+)?\d{1,2}:\d{2}(?::\d{2})?(?:\.\d+)?'
    '(?:$_offsetPattern)?' r'\s*(?:am|pm)?' '$_zone)?' // 2026-08-13 07:19:26, 2026-08-13:07:19:26, 2026-11-10T13:09:50.927+02:00
    r'|\d{1,2}[-/.]\d{1,2}[-/.]\d{2,4}(?:\s*(?:at|,)?\s*\d{1,2}:\d{2}(?::\d{2})?\s*(?:am|pm)?' '$_zone)?' // 13-08-2026 09:21:35 am, 13-08-2026, 10:29 am, 13.08.2026, 10/08/26
    '|\\d{1,2}(?:st|nd|rd|th)?[- /.]?' '$_monthPattern' r"(?:['\s/.-]+)(?:\d{4}|\d{2})(?:\s*(?:at|,)?\s*\d{1,2}:\d{2}(?::\d{2})?\s*(?:am|pm)?" '$_zone)?' // 11-Aug-26 12:30 pm, 06th Oct' 2026
    '|' '$_monthPattern' r'\s+\d{1,2}(?:st|nd|rd|th)?,?\s+(?:\d{4}|\d{2})(?:\s*(?:at|,)?\s*\d{1,2}:\d{2}(?::\d{2})?\s*(?:am|pm)?' '$_zone)?' // Sep 21, 2026 at 11:20:00
    r'|\d{1,2}[A-Za-z]{3}\d{2,4}(?:\s*(?:at|,)?\s*\d{1,2}:\d{2}(?::\d{2})?\s*(?:am|pm)?' '$_zone)?' // 11Aug26 12:30 pm
    r'|\d{1,2}[-/]\d{1,2}(?:\s*(?:at|,)?\s*\d{1,2}:\d{2}(?::\d{2})?\s*(?:am|pm)?' '$_zone)?' // 13-09 14:30, 13-09
    r')';

/// Optional "Ref 213313774670" / "Ref no 123456789" / "UTR: 123456789" / "RRN 316719288101"
/// directly after the date or merchant.
const String _ref = r'(?:[.\s]+(?:Ref(?:\s*no)?|UTR|RRN)\.?\s*:?\s*(?<ref>\w+))?';

class SmsParser {
  /// Country of the app currency. When null, [parse] runs no rules or templates.
  static String? region = 'IN';

  /// The app currency code. Messages naming another currency are skipped (#17).
  static String currency = 'INR';

  /// Shared date pattern with a named `date` capture for SMS pack templates.
  static const String datePattern = _date;

  static List<SmsPack> _packs = const [];

  static void registerPacks(List<SmsPack> packs) {
    _packs = List.unmodifiable(packs);
  }

  /// Tried in order, first match wins. The four verified shapes come first so
  /// they always win over the broader unverified ones below them.
  static final List<SmsTemplate> templates = <SmsTemplate>[
    // -- Verified against real messages -----------------------------------

    /// `Txn Rs.506.90\nOn HDFC Bank Card 8174\nAt SV2512112258548450219373@ \nby UPI 789574846858\nOn 13-09...`
    /// `Txn Rs.755.00\nOn HDFC Bank Card 8174\nAt hathwaymobileapp.76062993 \nby UPI 250214536533\nOn 01-09...`
    SmsTemplate(
      id: 'hdfc_card_upi',
      direction: TxnDirection.debit,
      pattern: _re('(?:Txn|Spent)(?:\\s+of)?\\s+$_cur$_amt\\s+(?:On|From)\\s+'
          r'(?<instrument>[^\n]*?)\s+(?:At|to|@)\s*(?<merchant>[^\n]*?)\s+'
          r'(?:by|via|Ref)\s*(?:UPI)?\s*(?<ref>\w+)\s+(?:On\s+)?'
          '$_date'),
    ),

    /// `INR 204.00 spent on YES BANK Card X2858 @UPI_GEORGE EGG CENTRE
    ///  13-08-2026 09:21:35 am. Avl Lmt INR 281,496.08.`
    /// `INR 750.00 spent on YES BANK Card X2858 @UPI_VALLI A 23-08-2026 10:29:37 am.`
    SmsTemplate(
      id: 'yes_card',
      direction: TxnDirection.debit,
      pattern: _re('$_cur$_amt\\s+(?:spent on|debited from)\\s+'
          r'(?<instrument>[^\n]*?)\s+(?:@|at|to)\s*(?<merchant>[^\n]*?)\s+'
          r'(?:on\s+)?'
          '$_date'),
    ),

    /// `Spent Rs.122.02 On HDFC Bank Card 6824 At INNOVATIVE RETAIL CONC
    ///  On 2026-08-13:07:19:26.Not You?`
    /// `Spent Rs.39791.72 From HDFC Bank Card x2227 At PZCREDIT9772829
    ///  On 2026-08-11:06:08:24 Bal Rs.210943.42`
    /// `Withdrawn Rs.5000 From HDFC Bank Card x*XXXX At +RAMAPURAM
    ///  On 2026-11-02:20:12:20 Bal Rs.[MASKED]`
    SmsTemplate(
      id: 'hdfc_card',
      direction: TxnDirection.debit,
      pattern: _re('(?:Spent|Withdrawn)\\s+$_cur$_amt\\s+(?:On|From)\\s+'
          r'(?<instrument>[^\n]*?)\s+(?:At|@|to)\s*(?<merchant>[^\n]*?)\s+'
          r'(?:On\s+)?'
          '$_date'),
    ),

    /// `Sent Rs.18.00 / From HDFC Bank A/C *0444 / To Saravana Medical /
    ///  On 10/08/26 / Ref 213313774670`  — one field per line. `.` does not
    /// cross a newline in Dart but `\s` does, hence `[^\n]*?` captures joined
    /// by `\s+`; the same pattern also matches the flattened single-line form.
    SmsTemplate(
      id: 'hdfc_upi_sent',
      direction: TxnDirection.debit,
      pattern: _re('Sent\\s+$_cur$_amt\\s+From\\s+'
          r'(?<instrument>[^\n]*?)\s+(?:To|@|at)\s*(?<merchant>[^\n]*?)\s+'
          r'(?:On\s+)?'
          '$_date$_ref'),
    ),

    /// Indian Bank UPI debit (date precedes merchant):
    /// `Sent Rs.90.00 from A/c *4668 on 12-10-26 to M/S.RAJALAKSHMI EDUCATION SERV.RRN 316719288101.Avl Bal Rs.778.39`
    SmsTemplate(
      id: 'indian_bank_upi_sent',
      direction: TxnDirection.debit,
      pattern: _re('Sent\\s+$_cur$_amt\\s+(?:from|From)\\s+'
          r'(?<instrument>[^\n]*?)\s+on\s+'
          '$_date'
          r'\s+(?:to|at|@)\s*(?<merchant>[^\n]+?)'
          r'(?:[.\s]+(?:Ref(?:\s*no)?|UTR|RRN)\.?\s*:?\s*(?<ref>\w+)|[.\s]+(?:Avl|Bal|Available|Not you)|$)'),
    ),

    /// `INR 160.00 spent using ICICI Bank Card XX8008 on 11-Aug-26 on
    ///  AMAZON PAY IN G. Avl Limit: INR 3,99,614.00.`
    SmsTemplate(
      id: 'icici_card',
      direction: TxnDirection.debit,
      pattern: _re('$_cur$_amt\\s+spent using\\s+'
          r'(?<instrument>[^\n]*?)\s+on\s+'
          '$_date'
          r'\s+(?:on|at|@|for)\s+(?<merchant>[^.\n]*?)\s*(?:[.\n]|$)'),
    ),

    /// RBL Bank credit card debit (Issue #105):
    /// `INR1,470.08 spent at KPK LAKSHMI AGENCIES on RBL Bank credit card (9019) on 02-11-2026.AVL limit- INR388,529.92. Not you? Call 02262327777`
    SmsTemplate(
      id: 'rbl_card',
      direction: TxnDirection.debit,
      pattern: _re('$_cur$_amt\\s+spent\\s+at\\s+'
          r'(?<merchant>[^\n]+?)\s+on\s+'
          r'(?<instrument>[^\n]+?)\s+on\s+'
          '$_date'
          r'(?:[.\s]+(?:Ref(?:\s*no)?|UTR|RRN)\.?\s*:?\s*(?<ref>\w+)|[.\s]+(?:AVL|Avl|Bal|Available|Avail|Not\s+you|Call)|$)'),
    ),

    /// HDFC Bank BillPay debit:
    /// `Bill Paid!\nICICIPruMF Bill XXBROKER-XXXXXX of Rs. 1000.00 paid on 07-Oct-2026 from HDFC Bank Account XXXXXXXXXXXXXX.\nBillPay Ref: XXXXXXXXXXXXXX`
    /// `Bill Paid!\nAxisMF Bill XXXXXX-XXXXXX of Rs. 500.00 paid on 05-Oct-2026 from HDFC Bank Account XXXXXXXXXXXXXX.\nBillPay Ref: XXXXXXXXXXXXXX`
    /// `Bill Paid!\nMiraeAssetMF Bill XXXXXX-XXXXXX of Rs. 1000.00 paid on 12-Oct-2026 from HDFC Bank Account XXXXXXXXXXXXXX.\nBillPay Ref: XXXXXXXXXXXXXX`
    SmsTemplate(
      id: 'hdfc_billpay',
      direction: TxnDirection.debit,
      pattern: _re(r'(?:Bill\s+Paid!?\s+)?'
          r'(?<merchant>[^\n!]+?)\s+Bill(?:\s+[^\n]*?)?\s+of\s+'
          '$_cur$_amt'
          r'\s+paid\s+on\s+'
          '$_date'
          r'\s+from\s+(?<instrument>[^\n.]+)\.?'
          r'(?:\s*BillPay\s+Ref\s*:?\s*(?<ref>[\w\-]+))?'),
    ),

    /// HDFC NetBanking / Online Banking debit alert (Issue #100):
    /// `Amt Deducted! Rs.11500 from your HDFC Bank A/c XX*XXXX for NEFT txn via HDFC Bank Online Banking Not you?Call 18002586161/SMS BLOCK OB to [PHONE]`
    SmsTemplate(
      id: 'hdfc_netbanking_deducted',
      direction: TxnDirection.debit,
      pattern: _re(r'Amt\s+Deducted!?\s+'
          '$_cur$_amt'
          r'\s+(?:from|From)\s+(?:your\s+)?(?<instrument>[^\n]+?)\s+for\s+'
          r'(?<merchant>[^\n]+?)(?:\s+txn)?\s+via\s+(?:[^\n]+?)'
          r'(?:(?:\s+on|\s+On)\s+'
          '$_date)?'
          r'(?:\s+(?:Not\s+you|Call|\.|$)|$)'),
    ),

    /// IRCTC RWallet debit alert (Issue #114):
    /// `Rs.167.70 debited from your RWallet Account on Nov  9 2026  8:56AM . Available Balance Rs.xxx.xx. Indian Railway`
    SmsTemplate(
      id: 'irctc_wallet_debit',
      direction: TxnDirection.debit,
      pattern: _re('$_cur$_amt\\s+debited\\s+from\\s+'
          r'(?:your\s+)?(?<instrument>[^\n]*?(?:RWallet|IRCTC\s+Wallet|Wallet)[^\n]*?)\s+on\s+'
          '$_date'
          r'(?:[.\s]+(?:Available\s+Balance|Avl\s+Bal|Bal|Available|Avail)[^.\n]*?(?:Rs\.?|INR)?\s*[\d,xX*.]+)?'
          r'[.\s]+(?<merchant>Indian\s+Railway|[^\n.]+?)\s*$'),
    ),

    /// SBI UPI credit / reversal alert (Issue #115):
    /// `Your A/C XXXXXXXXXXX has credit for UPI/REVERSAL/xxxx/yyyy of Rs 356.00 on 09/11/26. Avl Bal Rs xx,xxx.yy.-SBI`
    /// `Your A/C X1234 has credit for UPI/316719288101/SWIGGY of Rs 356.00 on 09/11/26. Avl Bal Rs 10,000.00.-SBI`
    SmsTemplate(
      id: 'sbi_upi_credit',
      direction: TxnDirection.credit,
      pattern: _re(r'(?:Your\s+)?(?<instrument>(?:A/[Cc]|a/c|Acct|Account)(?:\s*no\.?)?\s*(?:[Xx*]*\d+|[Xx*]{3,}))\s+'
          r'has\s+credit\s+for\s+'
          r'UPI/(?:REVERSAL/)?(?<ref>[\w\-]+)/(?<merchant>[^\n/]+?)\s+of\s+'
          '$_cur$_amt'
          r'\s+(?:on\s+date|on)\s+'
          '$_date'
          r'(?:[.\s]+(?:Avl|Bal|Available|Avail|Not\s+you|-SBI|\.|$)|$)'),
    ),

    /// SBI general credit alert:
    /// `Your A/C XXXXXXXXXXX has credit for SALARY of Rs 35,000.00 on 09/11/26. Avl Bal Rs xx,xxx.yy.-SBI`
    SmsTemplate(
      id: 'sbi_has_credit',
      direction: TxnDirection.credit,
      pattern: _re(r'(?:Your\s+)?(?<instrument>(?:A/[Cc]|a/c|Acct|Account)(?:\s*no\.?)?\s*(?:[Xx*]*\d+|[Xx*]{3,}))\s+'
          r'has\s+credit\s+for\s+'
          r'(?<merchant>[^\n]+?)\s+of\s+'
          '$_cur$_amt'
          r'\s+(?:on\s+date|on)\s+'
          '$_date'
          r'(?:[.\s]+(?:Ref(?:\s*no)?|UTR|RRN)\.?\s*:?\s*(?<ref>\w+)|[.\s]+(?:Avl|Bal|Available|Avail|Not\s+you|-SBI|\.|$)|$)'),
    ),

    // -- Unverified: written from each issuer's documented wording, not from
    //    a real message. Replace with the genuine body when one turns up.

    /// SBI UPI debit: `Dear UPI user A/C X1234 debited by 150.0 on date
    ///  11Aug26 trf to RAPIDO Refno 123456789`. No currency prefix, and SBI
    /// writes a single decimal place.
    SmsTemplate(
      id: 'sbi_upi_debit',
      direction: TxnDirection.debit,
      pattern: _re(r'(?<instrument>A/[Cc]\s*[Xx*]*\d+)\s+debited\s+by\s+'
          '$_amt'
          r'\s+(?:on\s+date|on)\s+'
          '$_date'
          r'\s+(?:trf\s+to|to|at|@)\s+(?<merchant>[^.\n]*?)\s+'
          r'(?:Ref(?:no)?|UTR)\.?\s*:?\s*(?<ref>\w+)'),
    ),

    /// Axis/Kotak/PNB/IDFC/Union-style debited from account alerts:
    /// `INR 500.00 debited from A/c no. XX1234 on 11-08-26 12:30:45 at AMAZON. Avl Bal INR 1000`
    /// `Rs 250.00 debited from a/c no. **1234 on 12-10-26 to SWIGGY Ref:123456789. Avail Bal: Rs 5000.00.`
    /// `INR 850.00 debited from A/c XX5678 on 12-10-26 14:20:00 txn-UPI AMAZON. Available Balance: INR 25400.00.`
    /// `Rs.1200.00 debited from PNB A/C *1234 on 12-10-26 by UPI Info: SWIGGY Bal: Rs.8500.00.`
    /// `Rs 150.00 debited from A/c *1234 on 12-10-26 to CHAI POINT Ref 456789 Bal: Rs 3400.00.`
    SmsTemplate(
      id: 'axis_debit',
      direction: TxnDirection.debit,
      pattern: _re('$_cur$_amt\\s+debited\\s+from\\s+'
          r'(?<instrument>[^\n]*?)\s+on\s+'
          '$_date'
          r'(?:\s+(?:infavour\s+of|towards|trf\s+to|by(?:\s+UPI)?|to|at|@|for)(?:\s+Info:?)?|[.\s\-]+(?:Info|txn-UPI):\s*|\s+txn-UPI\s*)\s*'
          r'(?<merchant>[^\n]+?)'
          r'(?:[.\s]+(?:Ref(?:\s*no)?|UTR|RRN)\.?\s*:?\s*(?<ref>\w+)|[.\s]+(?:Avl|Bal|Available|Avail|Not you|Call)|$)'),
    ),

    /// Kotak-style card debit: `Rs.500.00 spent on Kotak Bank Card X1234 on
    ///  11-Aug-26 at RAPIDO. Avl Limit Rs.1000`
    SmsTemplate(
      id: 'kotak_card_debit',
      direction: TxnDirection.debit,
      pattern: _re('$_cur$_amt\\s+spent\\s+(?:on|using)\\s+'
          r'(?<instrument>[^\n]*?)\s+on\s+'
          '$_date'
          r'\s+(?:at|to|@|towards)\s+(?<merchant>[^.\n]*?)\s*(?:[.\n]|$)'),
    ),

    /// Axis Bank multi-line UPI debit:
    /// `INR 3732.00 debited\nA/c no. XXXXXX\n21-10-26, 13:52:41\nUPI/P2M/XXXXXXXXXXXXXX/Sri Kauvery Medical\nNot you? SMS BLOCKUPI Cust ID to XXXXXXXXXXXXXX\nAxis Bank`
    SmsTemplate(
      id: 'axis_upi_multiline',
      direction: TxnDirection.debit,
      pattern: _re('$_cur$_amt\\s+debited\\s+'
          r'(?<instrument>(?:A/[Cc]|a/c|Acct|Account)(?:\s*no\.?)?\s*(?:[Xx*]*\d+|[Xx*]{3,}))\s+'
          '$_date'
          r'\s+UPI/(?:P2M|P2P)/(?<ref>[\w\-]+)/(?<merchant>[^\n]+?)'
          r'(?:[.\s]+(?:Not you|SMS BLOCK|Avl|Bal|Available|Axis Bank)|$)'),
    ),

    /// General account debited alerts:
    /// `Dear Customer, your a/c no. XXXXXXXX1234 is debited by Rs. 500.00 on 12-10-26 by UPI-ZOMATO-zomato@icici. Ref no 428192019283.`
    /// `Acct XX456 has been debited with INR 299.00 on 12-Oct-26 for UPI-SWIGGY. Bal: INR 8,210.50.`
    /// `Axis Bank Alert: Your A/C no. XXXXXX7890 is debited for INR 450.00 on 12-10-26. Info: POS-STARBUCKS.`
    /// `A/C 1234 debited by INR 500.00 on 12-10-26 10:30 trf to FLIPKART - Canara Bank. Bal: INR 12000.00.`
    /// `Bob A/c XX1234 debited by INR 350.00 on 12-10-26 towards UBER Ref 9876543210 Bal: INR 4500.00.`
    /// `Dear Customer, A/C X9012 is debited by Rs. 2450.00 on 12-OCT-26 infavour of AMAZON. Bal: Rs. 15000.00.`
    /// `Debit Alert! Your HDFC Bank A/c xxxxxx has been debited Rs 1117 on 06th Oct' 2026 via Debit Mandate for RAZORPAY_XXXXXX_XXXXX`
    SmsTemplate(
      id: 'general_acct_debited',
      direction: TxnDirection.debit,
      pattern: _re(r'(?:(?:Debit\s+)?Alert!?\s+)?(?:Dear\s+Customer,?\s+)?(?:[Yy]our\s+)?'
          r'(?<instrument>(?:[A-Za-z0-9]+\s+)*(?:A/[Cc]|a/c|Acct|Account)(?:\s*no\.?)?\s*(?:[Xx*]*\d+|[Xx*]{3,}))\s+'
          r'(?:is|has been)?\s*debited(?:\s+(?:by|with|for))?\s+'
          '(?:$_cur)?$_amt'
          r'\s+(?:on\s+date|on)\s+'
          '$_date'
          r'(?:\s+(?:infavour\s+of|towards|trf\s+to|via(?:\s+Debit)?(?:\s+Mandate)?(?:\s+for)?|by|to|at|@|for)|[.\s\-]+(?:Info|txn-UPI):\s*)\s*'
          r'(?<merchant>[^\n]+?)'
          r'(?:[.\s]+(?:Ref(?:\s*no)?|UTR|RRN)\.?\s*:?\s*(?<ref>\w+)|[.\s]+(?:Avl|Bal|Available|Avail|Not you|Call)|$)'),
    ),

    /// HDFC Cash Deposit Machine credit alert (Issue #99):
    /// `Deposited! INR 1,000.00 in HDFC Bank A/c XX*XXXX On 29/10/26 16:06:56 At HMT LAYOUT Via Cash Deposit Machine Bal: INR [MASKED]`
    SmsTemplate(
      id: 'hdfc_cash_deposit',
      direction: TxnDirection.credit,
      pattern: _re(r'Deposited!?\s+'
          '$_cur$_amt'
          r'\s+(?:in|into|to)\s+(?<instrument>[^\n]+?)\s+(?:On|on)\s+'
          '$_date'
          r'(?:(?:\s+(?:At|at)\s+[^\n]+?)?\s+(?:Via|via)\s+(?<merchant>Cash\s+Deposit\s+Machine|[^\n.]+?)|(?:\s+(?:At|at)\s+(?<merchant>[^\n.]+?)))'
          r'(?:[.\s]+(?:Bal|Avl|Available|Not you)|$)'),
    ),

    /// `Rs.500.00 credited to HDFC Bank A/c XX0444 from RAPIDO on 11/08/26
    ///  Ref 123456789`
    SmsTemplate(
      id: 'generic_credit_to',
      direction: TxnDirection.credit,
      pattern: _re('$_cur$_amt\\s+(?:has been\\s+)?credited\\s+to\\s+'
          r'(?<instrument>[^\n]*?)\s+(?:from|by)\s+(?<merchant>[^.\n]*?)\s+on\s+'
          '$_date$_ref'),
    ),

    /// `Rs.500.00 credited to HDFC Bank A/c XX0444 on 11/08/26 from RAPIDO Ref 123456789`
    SmsTemplate(
      id: 'generic_credit_date_first',
      direction: TxnDirection.credit,
      pattern: _re('$_cur$_amt\\s+(?:has been\\s+)?credited\\s+to\\s+'
          r'(?<instrument>[^\n]*?)\s+on\s+'
          '$_date'
          r'\s+(?:from|by)\s+(?<merchant>[^\n]+?)'
          r'(?:[.\s]+(?:Ref(?:\s*no)?|UTR|RRN)\.?\s*:?\s*(?<ref>\w+)|[.\s]+(?:Avl|Bal|Available|Avail|Not you|Call)|$)'),
    ),

    /// `Received Rs.500.00 in HDFC Bank A/c XX0444 from RAPIDO on 11/08/26
    ///  Ref 123456789`
    SmsTemplate(
      id: 'generic_received_in',
      direction: TxnDirection.credit,
      pattern: _re('Received\\s+$_cur$_amt\\s+(?:in|to|into)\\s+'
          r'(?<instrument>[^\n]*?)\s+(?:from|by)\s+(?<merchant>[^.\n]*?)\s+on\s+'
          '$_date$_ref'),
    ),

    /// SBI-style credit: `Your A/c XX1234 is credited with Rs.500 on 11-08-26
    ///  by RAPIDO`
    SmsTemplate(
      id: 'sbi_credit',
      direction: TxnDirection.credit,
      pattern: _re(r'(?<instrument>A/[Cc]\s*[Xx*]*\d+)\s+is\s+credited\s+with\s+'
          '$_cur$_amt'
          r'\s+on\s+'
          '$_date'
          r'\s+(?:by|from)\s+(?<merchant>[^.\n]*?)\s*(?:[.\n]|$)'),
    ),

    /// General account credited alerts:
    /// `A/c XX1234 credited with INR 500.00 on 12-10-26 by RAPIDO`
    /// `Acct XX1234 credited by Rs 1200.00 on 12-10-26-Info: SALARY. Bal: Rs 45000.00.`
    /// `A/C 1234 credited by INR 5000.00 on 12-10-26 10:30 by GOOGLE INDIA - Canara Bank. Bal: INR 17000.00.`
    SmsTemplate(
      id: 'general_acct_credited',
      direction: TxnDirection.credit,
      pattern: _re(r'(?<instrument>(?:[A-Za-z]+\s+)?(?:A/[Cc]|a/c|Acct|Account)(?:\s*no\.?)?\s*[Xx*]*\d+)\s+'
          r'(?:is|has been)?\s*credited\s+(?:with|by|for)\s+'
          '(?:$_cur)?$_amt'
          r'\s+(?:on\s+date|on)\s+'
          '$_date'
          r'(?:\s+(?:infavour\s+of|by|from|to|at|@)|[.\s\-]+(?:Info|txn-UPI):\s*)\s*'
          r'(?<merchant>[^\n]+?)'
          r'(?:[.\s]+(?:Ref(?:\s*no)?|UTR|RRN)\.?\s*:?\s*(?<ref>\w+)|[.\s]+(?:Avl|Bal|Available|Avail|Not you|Call)|$)'),
    ),
  ];

  static RegExp _re(String source) => RegExp(source, caseSensitive: false);

  static final _baseTransactionWords = RegExp(
    r'\b(rs\.?|inr|spent|debited|credited|txn|deducted|paid|deposited|withdrawn)\b',
    caseSensitive: false,
  );

  /// Flags possible transactions that match a base word or an active-region
  /// pack keyword, unless an active-region rule ignores the message.
  static bool looksLikeTransaction(String body) {
    if (_match(body, rulesOnly: true).classification == SmsClass.ignored) {
      return false;
    }
    if (_baseTransactionWords.hasMatch(body)) return true;
    for (final pack in _packs) {
      if (pack.country != region) continue;
      for (final pattern in pack.keywordPatterns) {
        if (pattern.hasMatch(body)) return true;
      }
    }
    return false;
  }

  /// A loose, standalone amount extraction for a message that failed a full
  /// [parse] — just the first currency-prefixed number in the body, with none
  /// of `parse`'s date/merchant requirements. Used only to pre-fill the Amount
  /// field when a user picks one of these out of the unadded-SMS inbox; never
  /// to auto-create a transaction on its own.
  static double? extractAmountOnly(String body) {
    final RegExpMatch? match = _re('$_cur$_amt').firstMatch(body);
    if (match == null) return null;
    final double? amount = parseAmount(_group(match, 'amount') ?? '', _inr);
    return (amount == null || amount <= 0) ? null : amount;
  }

  /// Standalone extraction of a card or account instrument from an SMS message
  /// that can be used to pre-fill the Payment Method in manual entry flows.
  static String? extractInstrumentOnly(String body) {
    // 1. If strict parser matches, return its paymentType
    final parsed = parse(body);
    if (parsed != null && parsed.paymentType.isNotEmpty && parsed.paymentType != 'Unknown') {
      return parsed.paymentType;
    }

    // 2. Loose extraction for bank cards and accounts
    final RegExp looseRe = RegExp(
      r'(?:On|From|using|spent on|debited from|credited to|in)\s+(?:your\s+)?'
      r'(?<instrument>[A-Za-z0-9\s*]+?(?:Bank\s+)?(?:Card|A/[Cc]|Account)\s*[Xx*]*\d+)',
      caseSensitive: false,
    );
    final match = looseRe.firstMatch(body);
    if (match != null) {
      final inst = _normalize(_group(match, 'instrument') ?? '');
      if (inst.isNotEmpty) return inst;
    }

    // 3. Fallback for standalone Card XXXX or A/C XXXX
    final RegExp fallbackRe = RegExp(
      r'\b(?<instrument>(?:[A-Za-z]+\s+)?(?:Card|A/[Cc])\s*[Xx*]*\d+)\b',
      caseSensitive: false,
    );
    final fallbackMatch = fallbackRe.firstMatch(body);
    if (fallbackMatch != null) {
      final inst = _normalize(_group(fallbackMatch, 'instrument') ?? '');
      if (inst.isNotEmpty) return inst;
    }

    return null;
  }

  /// Loose extraction of a transaction date and time from an SMS message body.
  /// Used for pre-filling the Date/Time field when an SMS is added manually or
  /// via the Unadded SMS inbox.
  static DateTime? extractDateOnly(String body, {DateTime? receivedAt}) {
    final parsed = parse(body, receivedAt: receivedAt);
    if (parsed != null) {
      if (parsed.hasExplicitTime || receivedAt == null) return parsed.date;
      return DateTime(
        parsed.date.year,
        parsed.date.month,
        parsed.date.day,
        receivedAt.hour,
        receivedAt.minute,
        receivedAt.second,
      );
    }

    final match = RegExp(_date, caseSensitive: false).firstMatch(body);
    if (match != null) {
      final raw = match.namedGroup('date') ?? match.group(0);
      if (raw != null) {
        final stamp = _parseDate(raw, defaultYear: receivedAt?.year ?? DateTime.now().year);
        if (stamp != null) {
          if (stamp.hasTime || receivedAt == null) return stamp.date;
          return DateTime(
            stamp.date.year,
            stamp.date.month,
            stamp.date.day,
            receivedAt.hour,
            receivedAt.minute,
            receivedAt.second,
          );
        }
      }
    }
    return receivedAt;
  }

  /// A full date (with any clock time) at the very start of [line], in any
  /// shape [_date] knows, and how many characters it took. Null when the line
  /// does not open with a date that names its year. Lets the statement reader
  /// read dates exactly as alerts are read.
  static ({DateTime date, bool hasTime, int end})? leadingDate(String line) {
    final match = _leadingDate.firstMatch(line);
    final raw = match?.namedGroup('date');
    if (raw == null || _numericShort.hasMatch(raw.trim())) return null;
    final stamp = _parseDate(raw);
    return stamp == null
        ? null
        : (date: stamp.date, hasTime: stamp.hasTime, end: match!.end);
  }

  /// Reads one date string in any shape [_date] knows. Null when it is not a date.
  static ({DateTime date, bool hasTime})? parseDate(String raw, {int? defaultYear}) {
    final stamp = _parseDate(raw, defaultYear: defaultYear);
    return stamp == null ? null : (date: stamp.date, hasTime: stamp.hasTime);
  }

  static final RegExp _leadingDate = RegExp('^$_date', caseSensitive: false);

  /// Standalone extraction of a merchant name from an SMS message.
  static String? extractMerchantOnly(String body) {
    final parsed = parse(body);
    if (parsed != null && parsed.merchant.isNotEmpty) {
      return parsed.merchant;
    }

    final match = RegExp(
      r'(?:at|to|@|towards|vpa)\s+([A-Za-z0-9\s._&/+-]+?)(?:\s+(?:on|by|via|Ref|UTR|Avl|Bal)|\.|$)',
      caseSensitive: false,
    ).firstMatch(body);
    if (match != null) {
      final cleaned = cleanMerchantName(match.group(1)!);
      if (cleaned.isNotEmpty && cleaned.length > 1) return cleaned;
    }
    return null;
  }

  /// Returns `null` for ignored messages and when no rule or template succeeds.
  /// Foreign-currency matches go to Unadded SMS (#17).
  ///
  /// [receivedAt] is when the SMS landed on the device. UPI alerts carry a date
  /// but no clock time; for those the arrival time-of-day is adopted so same-day
  /// rows sort sensibly. Pass nothing (manual paste) and they fall to midnight.
  static ParsedSms? parse(String body, {DateTime? receivedAt}) =>
      _match(body, receivedAt: receivedAt).parsed;

  /// Reports whether the message parsed, matched an ignore rule, or fell through.
  static SmsClass classify(String body, {DateTime? receivedAt}) =>
      _match(body, receivedAt: receivedAt).classification;

  static ({ParsedSms? parsed, SmsClass classification}) _match(
    String body, {
    DateTime? receivedAt,
    bool rulesOnly = false,
  }) {
    const unknown = (parsed: null, classification: SmsClass.unknown);
    ({ParsedSms? parsed, SmsClass classification}) checkCurrency(
      ParsedSms parsed,
    ) {
      final messageCurrency = parsed.currency;
      if (messageCurrency != null && messageCurrency != SmsParser.currency) {
        return unknown;
      }
      return (parsed: parsed, classification: SmsClass.parsed);
    }

    final activeRegion = region;
    if (activeRegion == null) return unknown;
    final profile = CurrencyProfile.byCountry(activeRegion);
    if (profile == null) return unknown;

    final packTemplates = <({List<PackTemplate> entries, String body})>[];
    for (final pack in _packs) {
      if (pack.country != activeRegion || (rulesOnly && pack.rules.isEmpty)) {
        continue;
      }
      var stripped = body;
      for (final pattern in pack.strip) {
        stripped = stripped.replaceAll(pattern, '');
      }
      if (!rulesOnly && pack.templates.isNotEmpty) {
        packTemplates.add((entries: pack.templates, body: stripped));
      }
      for (final rule in pack.rules) {
        if (!rule.appliesTo(stripped)) continue;
        if (rule.ignore) {
          return (parsed: null, classification: SmsClass.ignored);
        }
        final parsed = _parseRule(stripped, rule, profile, receivedAt);
        if (parsed != null) return checkCurrency(parsed);
      }
    }
    if (rulesOnly) return unknown;

    for (final candidate in packTemplates) {
      final parsed = _tryTemplates(
        candidate.body,
        candidate.entries.map((entry) => entry.template),
        profile,
        receivedAt,
      );
      if (parsed != null) return checkCurrency(parsed);
    }
    if (activeRegion == 'IN') {
      final parsed = _tryTemplates(body, templates, _inr, receivedAt);
      if (parsed != null) return checkCurrency(parsed);
    }
    return unknown;
  }

  static final _ruleCurrency =
      '(?<![\\p{L}])(?:${CurrencyProfile.allSpellingsPattern})(?![\\p{L}])';
  static final _ruleAmount = RegExp(
    '(?<prefix>$_ruleCurrency)\\s*(?<after>${SmsPack.numberPattern})'
    '|(?<before>${SmsPack.numberPattern})\\s*(?<suffix>$_ruleCurrency)',
    caseSensitive: false,
    unicode: true,
  );
  static final _nonTransactionAmountLabel = RegExp(
    r'\b(?:balance|bal|avl|available|fees?|charges?|limit)\b'
    r'(?:[^\S\r\n\u2028\u2029]|[:.]|\b(?:is|was)\b)*$',
    caseSensitive: false,
  );
  static final _ruleFee = RegExp(
    r'\b(?:fees?|(?:(?:transaction|sms\s+alert|withdraw)\s+)?charges?)\b'
    r'(?:[:\s]|\b(?:of|is|was|paid)\b)*'
    '(?:$_ruleCurrency\\s*)?'
    '(?<fee>${SmsPack.numberPattern})(?:\\s*$_ruleCurrency)?',
    caseSensitive: false,
    unicode: true,
  );
  static final _ruleReference = RegExp(
    r'\b(?:financial\s+transaction\s+id|ft\s+id|txid|transaction\s*id|ref\b)'
    r'[:.\s]*(?<ref>[a-z]*\d[a-z\d]*)\b',
    caseSensitive: false,
  );
  static final _ruleDate = RegExp(_date, caseSensitive: false);

  static ({double amount, String currency})? _findRuleAmount(
    String body,
    CurrencyProfile profile,
  ) {
    for (final match in _ruleAmount.allMatches(body)) {
      final start = match.start > 20 ? match.start - 20 : 0;
      if (_nonTransactionAmountLabel.hasMatch(
        body.substring(start, match.start),
      )) {
        continue;
      }
      final raw = match.namedGroup('after') ?? match.namedGroup('before')!;
      final amount = parseAmount(raw, profile);
      if (amount == null || amount <= 0) continue;
      final spelling =
          match.namedGroup('prefix') ?? match.namedGroup('suffix')!;
      final currency = CurrencyProfile.bySpelling(spelling)?.code;
      if (currency != null) return (amount: amount, currency: currency);
    }
    return null;
  }

  static ParsedSms? _parseRule(
    String body,
    PackRule rule,
    CurrencyProfile profile,
    DateTime? receivedAt,
  ) {
    final money = _findRuleAmount(body, profile);
    if (money == null) return null;
    final merchant = _findRuleMerchant(body, rule);
    if (merchant == null || merchant.trim().isEmpty) return null;
    final stamp = _findRuleDate(body, receivedAt);
    return ParsedSms(
      amount: money.amount,
      currency: money.currency,
      paymentType: rule.paymentType ?? 'Unknown',
      merchant: merchant,
      date: stamp.date,
      hasExplicitTime: stamp.hasTime,
      direction: rule.direction!,
      templateId: rule.id,
      fee: _findRuleFee(body, profile),
      reference: _findRuleReference(body),
      kind: rule.kind,
      echo: rule.echo,
    );
  }

  static double? _findRuleFee(String body, CurrencyProfile profile) {
    double? total;
    for (final match in _ruleFee.allMatches(body)) {
      final fee = parseAmount(match.namedGroup('fee')!, profile);
      if (fee != null) total = (total ?? 0) + fee;
    }
    return total;
  }

  static String _findRuleReference(String body) =>
      _normalize(_ruleReference.firstMatch(body)?.namedGroup('ref') ?? '');

  static _Stamp _findRuleDate(String body, DateTime? receivedAt) {
    final fallback = receivedAt ?? DateTime.now();
    for (final match in _ruleDate.allMatches(body)) {
      final stamp = _parseDate(
        match.namedGroup('date')!,
        defaultYear: fallback.year,
      );
      if (stamp == null) continue;
      if (stamp.hasTime) return stamp;
      return _Stamp(_withArrivalTime(stamp.date, receivedAt), hasTime: false);
    }
    return _Stamp(fallback, hasTime: false);
  }

  static final _ruleMerchantTrailingNumber = RegExp(
    r'\s+(?=[\dX*]*[\d*])[\d*X]{9,}$',
  );

  static String? _findRuleMerchant(String body, PackRule rule) {
    for (final pattern in rule.merchantPatterns) {
      for (final match in pattern.allMatches(body)) {
        final merchant = cleanMerchantName(match.namedGroup('merchant')!);
        if (merchant.isEmpty) continue;
        final trimmed = merchant
            .replaceFirst(_ruleMerchantTrailingNumber, '')
            .trim();
        return trimmed.isEmpty ? merchant : trimmed;
      }
    }
    return rule.defaultMerchant;
  }

  static ParsedSms? _tryTemplates(
    String body,
    Iterable<SmsTemplate> templates,
    CurrencyProfile profile,
    DateTime? receivedAt,
  ) {
    for (final template in templates) {
      final match = template.pattern.firstMatch(body);
      if (match == null) continue;

      // A template that matches but yields nonsense falls through to the next
      // one rather than rejecting the message outright.
      final amount = parseAmount(_group(match, 'amount') ?? '', profile);
      if (amount == null || amount <= 0) continue;

      final defaultYear = receivedAt?.year ?? DateTime.now().year;
      final dateRaw = _group(match, 'date');
      final _Stamp? stamp;
      if (dateRaw != null && dateRaw.trim().isNotEmpty) {
        stamp = _parseDate(dateRaw, defaultYear: defaultYear);
        if (stamp == null) continue;
      } else {
        final fallback = receivedAt ?? DateTime.now();
        stamp = _Stamp(fallback, hasTime: false);
      }

      final merchant = cleanMerchantName(_group(match, 'merchant') ?? '');
      if (merchant.isEmpty) continue;

      final instrument = _normalize(_group(match, 'instrument') ?? '');
      final currencyRaw = _group(match, 'currency');
      final feeRaw = _group(match, 'fee');
      final feeExtraRaw = _group(match, 'fee_extra');
      final fee = feeRaw == null ? null : parseAmount(feeRaw, profile);
      final feeExtra =
          feeExtraRaw == null ? null : parseAmount(feeExtraRaw, profile);

      return ParsedSms(
        amount: amount,
        paymentType: instrument.isEmpty ? 'Unknown' : instrument,
        merchant: merchant,
        date: stamp.hasTime
            ? stamp.date
            : _withArrivalTime(stamp.date, receivedAt),
        direction: template.direction,
        reference: _normalize(_group(match, 'ref') ?? ''),
        templateId: template.id,
        hasExplicitTime: stamp.hasTime,
        currency: currencyRaw == null
            ? null
            : CurrencyProfile.bySpelling(currencyRaw)?.code,
        fee: fee == null ? feeExtra : fee + (feeExtra ?? 0),
      );
    }
    return null;
  }

  /// `namedGroup` throws when the pattern has no such group, and `ref` is only
  /// present on some templates.
  static String? _group(RegExpMatch match, String name) =>
      match.groupNames.contains(name) ? match.namedGroup(name) : null;

  /// Trim and collapse runs of whitespace so "GEORGE  EGG CENTRE" and
  /// "GEORGE EGG CENTRE" become the same mapping key.
  static String _normalize(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ');

  /// Keeps the message's own date and borrows only the time of day, and only
  /// when the SMS arrived on that same date — a re-scan of the inbox therefore
  /// reproduces the identical timestamp and stays idempotent.
  static DateTime _withArrivalTime(DateTime date, DateTime? receivedAt) {
    if (receivedAt == null) return date;
    if (receivedAt.year != date.year ||
        receivedAt.month != date.month ||
        receivedAt.day != date.day) {
      return date;
    }
    return DateTime(date.year, date.month, date.day, receivedAt.hour,
        receivedAt.minute, receivedAt.second);
  }

  static const Map<String, int> _months = <String, int>{
    'jan': 1, 'january': 1,
    'feb': 2, 'february': 2,
    'mar': 3, 'march': 3,
    'apr': 4, 'april': 4,
    'may': 5,
    'jun': 6, 'june': 6,
    'jul': 7, 'july': 7,
    'aug': 8, 'august': 8,
    'sep': 9, 'sept': 9, 'september': 9,
    'oct': 10, 'october': 10,
    'nov': 11, 'november': 11,
    'dec': 12, 'december': 12,
  };

  static const Map<String, Duration> _zones = {'CAT': Duration(hours: 2)};

  static Duration? _parseOffset(String? value) {
    if (value == null) return null;
    final sign = value[0];
    if (sign != '+' && sign != '-') return _zones[value.toUpperCase()];
    final minutes = int.parse(value.substring(1, 3)) * 60 +
        int.parse(value.substring(4));
    return Duration(minutes: sign == '-' ? -minutes : minutes);
  }

  /// `yyyy-MM-dd[: ]HH:mm[:ss][.fff][+hh:mm]` with optional `T` or `:` or space
  static final RegExp _isoish = RegExp(
    r'^(\d{4})[-/.](\d{2})[-/.](\d{2})(?:[:\sT]+(?:at\s+)?(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\.\d+)?'
    '($_offsetPattern)?' r'\s*(am|pm)?(?:\s*(CAT))?)?$',
    caseSensitive: false,
  );

  /// `dd-MM-yyyy`, `dd/MM/yy`, `dd.MM.yyyy`, each with an optional `HH:mm[:ss]` and `am`/`pm`.
  static final RegExp _numeric = RegExp(
    r'^(\d{1,2})[-/.](\d{1,2})[-/.](\d{2,4})'
    r'(?:\s*(?:at|,)?\s*(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(am|pm)?(?:\s*(CAT))?)?$',
    caseSensitive: false,
  );

  /// `dd-MM` or `dd/MM` without year, with an optional `HH:mm[:ss]` and `am`/`pm`.
  static final RegExp _numericShort = RegExp(
    r'^(\d{1,2})[-/.](\d{1,2})'
    r'(?:\s*(?:at|,)?\s*(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(am|pm)?(?:\s*(CAT))?)?$',
    caseSensitive: false,
  );

  /// `11-Aug-26`, `11Aug26`, `11-Aug-2026`, `11 Aug 2026`, `06th Oct' 2026`, with an optional `HH:mm[:ss]` and `am`/`pm`.
  static final RegExp _named = RegExp(
    r'^(\d{1,2})(?:st|nd|rd|th)?[- /.]?([A-Za-z]{3,9})(?:[\s/.-]*|\x27\s*)(\d{2,4})'
    r'(?:\s*(?:at|,)?\s*(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(am|pm)?(?:\s*(CAT))?)?$',
    caseSensitive: false,
  );

  /// Month-first named: `Aug 11, 2026`, `Sep 21, 2026 at 11:20:00`
  static final RegExp _namedMonthFirst = RegExp(
    r'^([A-Za-z]{3,9})\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{2,4})'
    r'(?:\s*(?:at|,)?\s*(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(am|pm)?(?:\s*(CAT))?)?$',
    caseSensitive: false,
  );

  /// Every date shape in [_date] -> a `DateTime` plus whether the message
  /// actually carried a clock time. Parsed by hand rather than through
  /// `DateFormat` so lowercase "am" and uppercase "AM" both work with no
  /// locale data initialised, and so a two-digit year can be pivoted to 2000+.
  static _Stamp? _parseDate(String raw, {int? defaultYear}) {
    final value = raw.trim();

    final iso = _isoish.firstMatch(value);
    if (iso != null) {
      final hasTime = iso.group(4) != null;
      var hour = hasTime ? int.parse(iso.group(4)!) : 0;
      final meridiem = iso.group(8)?.toLowerCase();
      if (meridiem == 'pm' && hour != 12) hour += 12;
      if (meridiem == 'am' && hour == 12) hour = 0;
      return _build(
        year: int.parse(iso.group(1)!),
        month: int.parse(iso.group(2)!),
        day: int.parse(iso.group(3)!),
        hour: hour,
        minute: hasTime ? int.parse(iso.group(5)!) : 0,
        second: (hasTime && iso.group(6) != null)
            ? int.parse(iso.group(6)!)
            : 0,
        hasTime: hasTime,
        offset: _parseOffset(iso.group(7) ?? iso.group(9)),
      );
    }

    final numeric = _numeric.firstMatch(value);
    if (numeric != null) {
      return _fromParts(
        day: numeric.group(1)!,
        month: int.tryParse(numeric.group(2)!),
        year: numeric.group(3)!,
        match: numeric,
        offset: _parseOffset(numeric.group(8)),
      );
    }

    final numericShort = _numericShort.firstMatch(value);
    if (numericShort != null) {
      final month = int.tryParse(numericShort.group(2)!);
      if (month == null) return null;
      final hasTime = numericShort.group(3) != null;
      var hour = hasTime ? int.parse(numericShort.group(3)!) : 0;
      final meridiem = numericShort.group(6)?.toLowerCase();
      if (meridiem == 'pm' && hour != 12) hour += 12;
      if (meridiem == 'am' && hour == 12) hour = 0;
      return _build(
        year: defaultYear ?? DateTime.now().year,
        month: month,
        day: int.parse(numericShort.group(1)!),
        hour: hour,
        minute: hasTime ? int.parse(numericShort.group(4)!) : 0,
        second: (hasTime && numericShort.group(5) != null)
            ? int.parse(numericShort.group(5)!)
            : 0,
        hasTime: hasTime,
        offset: _parseOffset(numericShort.group(7)),
      );
    }

    final named = _named.firstMatch(value);
    if (named != null) {
      return _fromParts(
        day: named.group(1)!,
        month: _months[named.group(2)!.toLowerCase()],
        year: named.group(3)!,
        match: named,
        offset: _parseOffset(named.group(8)),
      );
    }

    final mFirst = _namedMonthFirst.firstMatch(value);
    if (mFirst != null) {
      return _fromParts(
        day: mFirst.group(2)!,
        month: _months[mFirst.group(1)!.toLowerCase()],
        year: mFirst.group(3)!,
        match: mFirst,
        offset: _parseOffset(mFirst.group(8)),
      );
    }

    return null;
  }

  /// Shared tail of [_numeric] and [_named]: both put the optional time in
  /// groups 4-7, so the 12-hour conversion lives in one place.
  static _Stamp? _fromParts({
    required String day,
    required int? month,
    required String year,
    required RegExpMatch match,
    Duration? offset,
  }) {
    if (month == null) return null;

    final hasTime = match.group(4) != null;
    var hour = hasTime ? int.parse(match.group(4)!) : 0;
    final meridiem = match.group(7)?.toLowerCase();
    if (meridiem == 'pm' && hour != 12) hour += 12;
    if (meridiem == 'am' && hour == 12) hour = 0;

    final parsedYear = int.parse(year);
    return _build(
      year: parsedYear < 100 ? 2000 + parsedYear : parsedYear,
      month: month,
      day: int.parse(day),
      hour: hour,
      minute: hasTime ? int.parse(match.group(5)!) : 0,
      second: (hasTime && match.group(6) != null)
          ? int.parse(match.group(6)!)
          : 0,
      hasTime: hasTime,
      offset: offset,
    );
  }

  /// `DateTime` silently rolls over out-of-range values (month 13 becomes
  /// January of the next year), so the ranges are checked before constructing.
  static _Stamp? _build({
    required int year,
    required int month,
    required int day,
    required int hour,
    required int minute,
    required int second,
    required bool hasTime,
    Duration? offset,
  }) {
    if (month < 1 || month > 12) return null;
    if (day < 1 || day > 31) return null;
    if (hour > 23 || minute > 59 || second > 59) return null;
    return _Stamp(
      offset == null
          ? DateTime(year, month, day, hour, minute, second)
          : DateTime.utc(year, month, day, hour, minute, second)
              .subtract(offset)
              .toLocal(),
      hasTime: hasTime,
    );
  }
}

/// A parsed timestamp, plus whether the SMS spelled out a clock time or only a
/// calendar date.
class _Stamp {
  const _Stamp(this.date, {required this.hasTime});

  final DateTime date;
  final bool hasTime;
}

/// Strips bank gateway transport prefixes like `UPI_`, `UPI-`, `UPI/`, or `UPI `
/// from raw merchant names while keeping the merchant's original text casing.
String cleanMerchantName(String value) {
  var trimmed = value.trim().replaceAll(RegExp(r'\s+'), ' ');
  final prefixRe = RegExp(
    r'^(?:upi|pos|info:?\s*pos|info:?|trf\s+to|txn-upi|infavour\s+of)[\s_\-\/:]+',
    caseSensitive: false,
  );
  while (prefixRe.hasMatch(trimmed)) {
    trimmed = trimmed.replaceFirst(prefixRe, '').trim();
  }
  trimmed = trimmed.replaceFirst(RegExp(r'^m/s\.?\s*', caseSensitive: false), '');
  trimmed = trimmed.replaceFirst(RegExp(r'^\+\s*'), '');
  var cleaned = trimmed.replaceFirst(RegExp(r'[@.]+$'), '').trim();
  cleaned = cleaned.replaceFirst(
    RegExp(r'-[a-zA-Z0-9.]+@[a-zA-Z0-9]+$', caseSensitive: false),
    '',
  ).trim();
  cleaned = cleaned.replaceFirst(
    RegExp(r'\s*-\s*[A-Za-z\s]*Bank$', caseSensitive: false),
    '',
  ).trim();
  return cleaned.isEmpty ? trimmed : cleaned;
}
