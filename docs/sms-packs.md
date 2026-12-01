# SMS packs

A pack is a JSON file of phrase rules and regex templates for one country. Packs
let a bank be added without Dart code. `lib/src/core/sms_pack.dart` reads them and
`SmsParser.registerPacks` makes them live.

## Shape

```json
{
  "id": "rw_mtn_momo",
  "country": "RW",
  "senders": ["M-Money"],
  "keywords": ["received", "FT Id"],
  "strip": ["^\\*16[45]\\*S\\*", "\\*EN#$"],
  "templates": [
    {
      "id": "momo_sent",
      "direction": "debit",
      "pattern": "{amount}\\s*{currency} transferred to {merchant} \\(.*?\\) at {date}\\s*\\.Fee:\\s*{fee}\\s*RWF\\..*",
      "samples": [
        {
          "text": "*165*S*2200 RWF transferred to JOHN DOE (2507XXXXXXXX) at 2026-11-18 09:41:15 .Fee: 100RWF.Balance: 12345RWF.*EN#",
          "expect": {"direction": "debit", "amount": 2200, "merchant": "JOHN DOE", "date": "2026-11-18T09:41:15", "ref": "", "fee": 100, "currency": "RWF"}
        }
      ],
      "negatives": ["Your one-time code is 123456"]
    }
  ]
}
```

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | Unique pack name. |
| `country` | yes | ISO country code with a currency in the registry (`currency.dart`). The parser runs a pack only when `SmsParser.region` equals it. |
| `senders` | yes | Sender ids. Stored, not matched yet (sender matching is #16). |
| `keywords` | no | Words or phrases (case-insensitive, whole words) that make `SmsParser.looksLikeTransaction` flag a message as a possible transaction when `SmsParser.region` equals the pack's country, so unmatched messages reach Unadded SMS. |
| `strip` | no | Regexes removed from the body (in order, every occurrence) before this pack's rules and templates run. For wrappers such as MoMo's `*165*S*` and `*EN#`. |
| `paymentType` | no | Payment type reported on rule results; `Unknown` when absent. |
| `templates` | when `rules` is empty or omitted | Templates in matching order. A pack needs at least one template or rule. |
| `rules` | when `templates` is empty or omitted | Phrase rules in matching order (below). |
| `templates[].id` | yes | Reported as `ParsedSms.templateId`. |
| `templates[].direction` | yes | `debit` or `credit`. |
| `templates[].pattern` | yes | A Dart regex with placeholders (below). Must contain `{amount}` and `{merchant}`. |
| `templates[].samples` | no | Objects `{text, expect}`. The CI sample test (#13) checks each one gives its `expect` values. |
| `templates[].negatives` | no | Messages that must not parse. |

## Patterns

The pattern is wrapped as `^\s*(?:pattern)\s*$`, case-insensitive, with `.` matching
newlines. It must cover the whole message (after `strip`), so end it with `.*` when the
tail does not matter. Backslashes are doubled in JSON.

| Placeholder | Becomes | Notes |
|---|---|---|
| `{amount}` | `(?<amount>\d(?:[\d.,]*\d)?)` | Read with `parseAmount` for the pack's currency. A shape it rejects (`1.234,56`) makes the template fall through. |
| `{fee}` | same, as `fee` | Optional. Fills `ParsedSms.fee`. |
| `{fee_extra}` | same, as `fee_extra` | Optional second charge, added to `fee`. |
| `{currency}` | any registry spelling, longest first | Fills `ParsedSms.currency` with the code (`RWF`, `USD`). Place it before or after `{amount}`; write `\s*` or a space between them yourself. Wrap it in `(?:...)?` when it can be missing. |
| `{date}` | the parser's date pattern | Every shape `SmsParser.parseDate` reads. Optional: without it the arrival time is used. |
| `{merchant}` | `(?<merchant>.+?)` | Lazy, so it ends at whatever follows it in the pattern (` \(`, ` at `, ` was `, `\.`). |
| `{instrument}` | `(?<instrument>.+?)` | Card or account; `Unknown` when absent. |
| `{ref}` | `(?<ref>\w+)` | Reference; `''` when absent. |

Each placeholder may appear once. Any other `{name}` is an error. Regex quantifiers
like `{2}` are unaffected.

## Rules

Use phrase rules when several message layouts share recognizable wording.

```json
{
  "id": "rw_cashout",
  "country": "RW",
  "senders": ["M-Money"],
  "rules": [
    {"id": "cashout_reminder", "kind": "ignore", "when": ["cash withdrawal reminder"]},
    {
      "id": "cashout",
      "kind": "transfer_out",
      "direction": "debit",
      "when": ["cash withdrawal", "agent"],
      "unless": ["failed"],
      "merchant": ["agent {merchant} ("],
      "defaultMerchant": "Mobile Money",
      "samples": [
        {
          "text": "Cash withdrawal of 2200 RWF at agent JOHN DOE (2507XXXXXXXX)",
          "expect": {"amount": 2200, "merchant": "JOHN DOE", "kind": "transfer_out"}
        }
      ],
      "negatives": ["Cash withdrawal of 2200 RWF at agent JOHN DOE failed"]
    }
  ]
}
```

| Rule field | Required | Meaning |
|---|---|---|
| `id` | yes | Non-empty string reported as `ParsedSms.templateId`. |
| `kind` | no | `expense` (default), `transfer_out`, `transfer_in`, or `ignore`. |
| `direction` | except for `ignore` | `debit` or `credit`. |
| `when` | yes | All phrases must occur as case-insensitive substrings of the stripped body. Supply at least one non-empty phrase. |
| `unless` | no | Any matching substring blocks the rule, using the same case-insensitive comparison. |
| `merchant` | if a transaction rule has no default | Patterns tried in order anywhere in the body. Each accepts `{merchant}` as its sole placeholder, exactly once. Surrounding text is literal and case-insensitive. Each run of whitespace matches one or more whitespace characters. The capture ends at the following literal, or at the end of the line when the placeholder is last. After cleaning the capture, the parser removes one trailing whitespace-separated token of nine or more characters consisting of digits, asterisks, or uppercase `X`, provided it contains at least one digit or asterisk and a merchant name remains. |
| `defaultMerchant` | if a transaction rule has no merchant patterns | String used when no pattern yields a usable merchant name. |
| `echo` | no | Boolean reported on `ParsedSms`. Defaults to `false`. |
| `samples` | no | Objects with `text` and an optional `expect`. |
| `negatives` | no | Message strings used to check the rule's scope. |

The finders scan the stripped message:

- **Amount and currency.** Take the first positive amount next to a registry
  currency spelling on either side. Skip amounts immediately following a
  same-line balance, available balance, fee, charge, or limit label.
- **Fee.** Add amounts after `Fee`, `Fees`, `Fee paid`, `Charge(s)`,
  `Transaction charge(s)`, `SMS alert charge(s)`, or `withdraw charge(s)`.
  Currency spellings are optional.
  With no charge found, `fee` is `null`.
- **Reference.** Take the first alphanumeric token containing a digit after
  `Financial Transaction Id`, `FT Id`, `TxId`, `TransactionId`, `Transaction Id`,
  or `Ref`. With no reference found, use an empty string.
- **Date.** Take the first date the shared parser accepts. A date without a clock
  time can borrow the arrival time on the same day. With no date, use the arrival
  timestamp or the current time. `hasExplicitTime` reflects a clock time in the body.

A transaction rule falls through when it cannot find an amount or a usable
merchant. Rule results use the pack's `paymentType`, defaulting to `Unknown`.

The sample checker requires a transaction sample to match the rule's id and its
`expect` values. It accepts `amount`, `fee`, `merchant`, `ref`, `currency`,
`direction`, `date`, `kind`, and `echo`. A foreign-currency sample must return
`null`. A transaction rule's negative may match a different rule or template.
Ignore samples must classify as `ignored` and can omit `expect`. Ignore negatives
must classify as `parsed` or `unknown`.

## Loading

- `SmsPack.parse(json)` returns an `SmsPack` or throws `FormatException` naming the pack,
  the rule or template when applicable, and the problem.
- `SmsPack.loadAll(jsons)` parses many. With asserts on (debug, tests) a bad pack throws;
  in release it is skipped with a log line.
- `SmsParser.registerPacks(packs)` replaces the registered packs.
- `SmsParser.region` is the app currency's country. Try all active-country pack
  rules first, then all active-country pack templates, then the built-in Dart
  templates for `IN`. Each pass uses pack registration order and entry order
  within each pack.
- `SmsParser.classify` returns `parsed` for a successful transaction. An earlier
  matching ignore rule stops matching, makes `parse` return `null`, and classifies
  the message as `ignored`. A failed match or a result in a currency other than
  `SmsParser.currency` is `unknown`.
- `SmsParser.looksLikeTransaction` suppresses ignored messages. Otherwise, the
  English base words and active-region pack keywords flag possible transactions
  for Unadded SMS.
- `kSmsEngineVersion` in `lib/src/core/constants.dart` is `3`. Bump it when the
  engine or bundled packs change so the app can re-read the inbox once.
