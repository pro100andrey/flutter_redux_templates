/// Whether a name refers to a substate or a page.
///
/// Its own file because naming and removal speak of it without locating a
/// project, which is what `TargetResolver` does with it.
enum ArtifactKind { substate, page }
