import 'references/action.dart';
import 'references/async_redux.dart';
import 'references/inspect.dart';
import 'references/model.dart';
import 'references/package.dart';
import 'references/remove.dart';
import 'references/screen.dart';
import 'references/state.dart';
import 'references/widget.dart';

/// The texts beside the skill: what an artifact is in this architecture, and
/// what the help of its commands does not say.
///
/// By artifact and not by command. A slice, its fields and its selectors are
/// one job and three commands, and a page is a connector with a route: one text
/// each, where a text per command said the same thing twice.
///
/// Nothing here repeats a flag's help. That is one `frx help` away, always
/// right, and a copy of it made the skills stale with every reworded flag.
enum Reference {
  state,
  action,
  screen,
  widget,
  model,
  package,
  remove,
  inspect,
  asyncRedux;

  /// Where the text is, from the skill's own folder — what the table links to.
  String get path => switch (this) {
    asyncRedux => 'references/async-redux.md',
    _ => 'references/$name.md',
  };

  String get text => switch (this) {
    state => stateReference,
    action => actionReference,
    screen => screenReference,
    widget => widgetReference,
    model => modelReference,
    package => packageReference,
    remove => removeReference,
    inspect => inspectReference,
    asyncRedux => asyncReduxReference,
  };
}
