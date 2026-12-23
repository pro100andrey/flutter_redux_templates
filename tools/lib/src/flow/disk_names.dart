/// Names a reader finds on disk — a folder, a file's stem, a route type — as
/// the conventions spell them, or null when they are not names at all.
///
/// A scaffolder is handed a name and refuses a bad one; a reader is handed
/// whatever somebody wrote. `_shared/` and `2fa/` sit under `redux/`, a file
/// of private steps has no class to be named by, and `next ?? HomeRoute()`
/// is a navigation target. None of them is a reason to stop reading the rest
/// of the project, so every reader asks here and gets null, never an
/// exception.
library;

import '../model/page_artifact.dart';
import '../util/casing.dart';

/// [name] cased, or null when [Casing] will not take it.
Casing? casingOf(String name) {
  try {
    return Casing.parse(name);
  } on FormatException {
    return null;
  }
}

/// The page [routeType] names — `LogInRoute` → the `logIn` page — or null
/// when it is not a `<Pascal>Route` any page could be called by.
PageArtifact? pageOfRoute(String routeType) {
  try {
    return PageArtifact.fromRouteType(routeType);
  } on FormatException {
    return null;
  }
}
