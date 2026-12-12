/// Version of the classification output (lifts, runs, stats).
///
/// Bump it whenever a change can alter what the classifier produces for the
/// same stored points: thresholds, filters, new or changed stats fields. The
/// cached day summaries are stamped with it, so after a bump History recomputes
/// every day instead of showing numbers from the old rules.
///
/// 4: altitude fused with the barometer where fixes carry a pressure.
/// 5: positions believed over a reported speed stuck at nothing.
/// 6: speed smoothed over three fixes, not five: short bursts keep their top speed.
/// 7: stopped time split into lift queues, pauses on runs and the rest.
/// 8: speed along the slope, not over the map; the fastest second of a run stands.
const int analysisVersion = 8;
