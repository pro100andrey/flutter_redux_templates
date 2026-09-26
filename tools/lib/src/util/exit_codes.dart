/// The exit codes frx returns, named once.
///
/// Shells and CI branch on them, and the editor reads them back through the
/// generated `contract.ts` — so each is spelled here and nowhere else as a
/// bare number.
library;

/// A check ran and found what it looks for: `doctor` errors, orphans under
/// `graph --fail-on-orphans`, stale docs under `flow --md --check`, an
/// available release under `upgrade --check`.
///
/// Not a failure of frx: the answer is in the output, and the code only lets
/// a script branch on it.
const exitFound = 1;

/// You used it wrong: bad flags, an unknown kind, an ambiguous name.
///
/// sysexits.h's `EX_USAGE`. The editor raises a disambiguation picker on it.
const exitUsage = 64;

/// It could not be done: not inside a project, a shape frx cannot wire, a
/// changeset that failed and was rolled back.
///
/// sysexits.h's `EX_SOFTWARE`. The editor keys on it to offer an overwrite.
const exitFailure = 70;
