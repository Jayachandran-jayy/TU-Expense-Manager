/// Constants both the app and the web build need.
///
/// They live in their own file, with no imports at all, because everything else
/// under `core/` may depend on them and nothing may depend on a platform.
/// `AppDatabase` re-exposes the first two under its own names, so the README and
/// anything reading `AppDatabase.uncategorized` keeps working.
library;

/// The category every uncategorized row is filed under, and the one category
/// that cannot be deleted. Compared case-insensitively wherever it is used.
const String kUncategorized = 'Uncategorized';

/// The database schema this build understands. A backup or snapshot stamped
/// with a *higher* number is refused rather than imported — it may hold columns
/// this build has never heard of.
const int kSchemaVersion = 15;

/// Reserved for own-account transfers and created on demand outside the default
/// list. It is excluded from all ledger totals and cannot be deleted.
const String kTransfersCategory = 'Transfers';

/// The longest note that is stored. Generous for the sentence a note actually
/// is, and short enough that no single one can dominate the tile it annotates.
const int kNoteMaxLength = 140;

/// Paise. Amounts are doubles, so three ways through ₹0.10 cannot land exactly;
/// anything under half a paisa is a rounding artefact rather than a real gap.
const double kSplitTolerance = 0.005;

/// True when compiled with `--dart-define=FDROID_BUILD=true`. Disables the
/// auto-updater to comply with F-Droid's inclusion policies.
const bool isFDroidBuild = bool.fromEnvironment('FDROID_BUILD', defaultValue: false);

/// Base URL and public anon key of the Supabase project that receives anonymous
/// SMS samples. Supplied with `--dart-define`. The anon key can insert rows only
/// (see `server/contrib/schema.sql`), so shipping it is safe. Left empty, the
/// feature is hidden.
const String kContributionUrl = String.fromEnvironment('CONTRIB_URL');
const String kContributionKey = String.fromEnvironment('CONTRIB_KEY');

/// True when the build carries a contributions backend.
const bool isContributionConfigured = kContributionUrl != '' && kContributionKey != '';

/// Bumped whenever the SMS engine or bundled packs change; a change triggers one full inbox rescan.
const int kSmsEngineVersion = 3;
