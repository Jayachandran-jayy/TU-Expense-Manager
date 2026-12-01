# SMS template packs

A pack is a JSON file of SMS templates for one country. Packs let a bank be added
without Dart code. `lib/src/core/sms_pack.dart` reads them; `SmsParser.registerPacks`
makes them live.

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
| `strip` | no | Regexes removed from the body (in order, every occurrence) before this pack's templates run. For wrappers such as MoMo's `*165*S*` and `*EN#`. |
| `templates` | yes, non-empty | Tried in order; first valid match wins. |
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

## Loading

- `SmsPack.parse(json)` returns an `SmsPack` or throws `FormatException` naming the pack,
  the template and the problem.
- `SmsPack.loadAll(jsons)` parses many. With asserts on (debug, tests) a bad pack throws;
  in release it is skipped with a log line.
- `SmsParser.registerPacks(packs)` replaces the registered packs.
- `SmsParser.region` is the app currency's country. `IN` runs the built-in Dart
  templates first, and packs run only for their country. `SmsParser.currency` is
  the app currency code. Messages naming another currency go to Unadded SMS.
  Currencies with no country (EUR) run no templates. If a country has no templates
  (e.g. Kenya for KES), nothing parses and likely transactions go to Unadded SMS
  until a pack is added.
- `SmsParser.looksLikeTransaction` uses English base words and the active region's
  pack keywords. A currency next to a number does not count on its own because
  promos can quote prices, so packs list keywords for their transaction messages.
