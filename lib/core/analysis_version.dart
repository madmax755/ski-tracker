/// Version of the classification output (lifts, runs, stats).
///
/// Bump it whenever a change can alter what the classifier produces for the
/// same stored points: thresholds, filters, new or changed stats fields. The
/// cached day summaries are stamped with it, so after a bump History recomputes
/// every day instead of showing numbers from the old rules.
const int analysisVersion = 3;
