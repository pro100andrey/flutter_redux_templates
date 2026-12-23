/// The actions on disk, under the identity the graph knows them by — and the
/// one rule for which of them a dispatch means, which the page walk and the
/// graph both resolve by.
///
/// Read from disk rather than from the page flows: an action no page reaches
/// still exists, and leaving it out would hide exactly the dead code the
/// orphan list is meant to surface.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../ast/source_index.dart';
import '../workspace/frx_workspace.dart';
import 'disk_names.dart';
import 'flow_model.dart';

/// What one action file holds: every action class it declares, and the action
/// files its imports resolve to.
typedef ActionsRead = ({List<ActionInfo> infos, Map<String, File> actionFiles});

/// An action plus the identity the graph knows it by.
class GraphAction {
  const GraphAction({
    required this.name,
    required this.substate,
    required this.file,
    required this.info,
    required this.imports,
    required this.isMain,
    required this.sharesFile,
  });

  /// The name no other action has: `logIn.SetEmailAction` — the substate
  /// and the class — and for a private class the file's action between them,
  /// `setup.InstallSkillsAction._AgentWorking`. The graph's node id is this
  /// behind the kind, and is spelled there.
  final String name;
  final String substate;
  final String file;
  final ActionInfo info;

  /// The action files this action's own imports resolve to — carried from the
  /// same parse that produced [info], so following a cascade costs nothing.
  final Map<String, File> imports;

  /// Whether this is the file's first action — the one the file is named for,
  /// and the one that owns the file for every sweep that attributes by file.
  final bool isMain;

  /// Whether the file declares other actions beside this one, in which case
  /// the node carries a line so it opens at the right class.
  final bool sharesFile;

  String get className => info.className;
}

/// Every action under `business/lib/redux/*/actions/`, looked up the ways a
/// reader asks for one: by file and class, by class name, by mixin — and by
/// what a dispatch of a class name means, see [resolve].
///
/// A file is read the first time something asks about it. A page's walk asks
/// about the files its dispatches import, and only a dispatch no import
/// accounts for asks about them all.
class ActionIndex {
  /// The actions under [workspace]'s substates, each file read through the
  /// function given.
  ActionIndex(FrxWorkspace workspace, this._read)
    : _files = _actionFilesIn(workspace);

  final ActionsRead Function(File) _read;

  /// Every file that may hold an action, by canonical path, in listing order,
  /// with the substate its folder names.
  final Map<String, ({String substate, File file})> _files;

  /// Each file's actions, once it has been read.
  final _byPath = <String, List<GraphAction>>{};

  /// A folder whose name casing will not take — `_shared/`, `2fa/` — is not
  /// a substate however it is laid out, and its actions have no substate to
  /// be named under; they are left out rather than stopping every read.
  static Map<String, ({String substate, File file})> _actionFilesIn(
    FrxWorkspace workspace,
  ) => {
    for (final dir in workspace.substateDirsIn())
      if (Directory(p.join(dir.path, 'actions')) case final actions
          when actions.existsSync())
        if (casingOf(p.basename(dir.path)) case final substate?)
          for (final file in sourceIndex.filesUnder(actions))
            sourceIndex.keyOf(file.path): (
              substate: substate.camel,
              file: file,
            ),
  };

  /// The actions [file] declares, main first — empty when frx models none
  /// there.
  List<GraphAction> inFile(File file) {
    final key = sourceIndex.keyOf(file.path);
    final listed = _files[key];
    if (listed == null) {
      return const [];
    }
    return _byPath[key] ??= _actionsOf(listed.substate, listed.file);
  }

  List<GraphAction> _actionsOf(String substate, File file) {
    final read = _read(file);
    // A file here need not hold an action. The template's own idiom is a
    // `mixin … on Action` with the shared `reduce()`, and a mixin is never
    // dispatched — so a node for it could only ever be reported as reached
    // by nobody.
    if (!read.infos.first.declaresClass) {
      return const [];
    }
    final main = read.infos.first.className;
    final stem = p.basenameWithoutExtension(file.path);
    final qualifier = main.startsWith('_')
        ? casingOf(stem)?.pascal ?? stem
        : main;
    return [
      for (final (i, info) in read.infos.indexed)
        GraphAction(
          name: _nameOf(substate, qualifier, info.className),
          substate: substate,
          file: file.path,
          info: info,
          imports: read.actionFiles,
          isMain: i == 0,
          sharesFile: read.infos.length > 1,
        ),
    ];
  }

  /// `<substate>.<Class>` for a public class. A private one is
  /// library-private, so two files in one substate may each declare a
  /// `_Started` — and did, on the project this was written against. Its name
  /// is qualified with the file, named by the action the file is for:
  /// `setup.InstallSkillsAction._AgentWorking`. The main action's
  /// class rather than the file's stem, because the class is what the rest of
  /// the graph shows and the two need not agree — `register_mcp_action.dart`
  /// declares `InstallMcpAction`. The stem stands in only for a file whose
  /// main action is itself private.
  static String _nameOf(
    String substate,
    String qualifier,
    String className,
  ) => className.startsWith('_')
      ? '$substate.$qualifier.$className'
      : '$substate.$className';

  /// Every action, file by file in listing order, each file's in source
  /// order with the main one first.
  Iterable<GraphAction> get all sync* {
    for (final listed in _files.values) {
      yield* inFile(listed.file);
    }
  }

  /// The action called [className] in [file], or null when the file declares
  /// no such action.
  GraphAction? at(File file, String className) {
    for (final a in inFile(file)) {
      if (a.className == className) {
        return a;
      }
    }
    return null;
  }

  /// The modelled action a dispatch of [className] means, or null when there
  /// is none to name.
  ///
  /// [imported] is where the dispatcher's imports say the class lives, when
  /// they say. Failing that, the dispatcher's own file [dispatcher] is tried:
  /// an action dispatching a step declared beside it, or a file's second
  /// action dispatching its first, imports nothing to find it by. A class the
  /// file holds that is not an action is not one here either — never the
  /// file's main action standing in for it.
  ///
  /// Failing both, a class name exactly one substate declares is taken as
  /// that action, and the answer says it was inferred: the import it came
  /// through was one frx does not follow — a barrel it could not read, a
  /// `part`, a conditional import — and a name only one action has is better
  /// evidence than no answer at all, which reads as "nothing dispatches this".
  /// Two candidates stay unresolved; picking one would be a guess.
  ///
  /// **Never when an import named the file.** An app-level `LogOutAction`
  /// imported from `app/lib/navigation/` is not in the index, and a
  /// substate's `LogOutAction` is not what the file imported, however unique
  /// its name — see [declaredIn] for reading the one it did.
  ({GraphAction action, bool inferred})? resolve(
    String className, {
    required File? imported,
    required File dispatcher,
  }) {
    final read =
        (imported == null ? null : at(imported, className)) ??
        at(dispatcher, className);
    if (read != null) {
      return (action: read, inferred: false);
    }
    // Never a private one: `_Started` is its own library's, and the one in
    // another file is not the one this file names.
    final named = imported != null || className.startsWith('_')
        ? const <GraphAction>[]
        : this.named(className);
    return named.length == 1 ? (action: named.single, inferred: true) : null;
  }

  /// Whether [file] is one the index lists — under a substate's `actions/` —
  /// whether or not it declares an action.
  bool holds(File file) => _files.containsKey(sourceIndex.keyOf(file.path));

  /// What the action called [className] in [file] does, wherever [file] is —
  /// or null when it declares no such action.
  ///
  /// For an import that names a file the index does not list: an action
  /// the app package declares beside its router, or one under a folder that
  /// is not a substate's, is an action all the same, and what it writes and
  /// where it navigates is what the page that dispatches it does. It has no
  /// node in the graph — the graph's identity is the substate — but the
  /// file says exactly what it is.
  ActionInfo? declaredIn(File file, String className) {
    if (holds(file)) {
      return at(file, className)?.info;
    }
    final infos = _unlisted[sourceIndex.keyOf(file.path)] ??= _read(file).infos;
    for (final info in infos) {
      if (info.declaresClass && info.className == className) {
        return info;
      }
    }
    return null;
  }

  /// The actions of the files [declaredIn] was asked about that the index
  /// does not list, once each.
  final _unlisted = <String, List<ActionInfo>>{};

  /// Every action called [className] — one per substate that declares it,
  /// which is why a bare class name cannot be a node's name.
  List<GraphAction> named(String className) => _byClass[className] ?? const [];

  /// Every action carrying [mixin] in its `with` clause.
  List<GraphAction> withMixin(String mixin) => _byMixin[mixin] ?? const [];

  late final Map<String, List<GraphAction>> _byClass = _group(
    (a) => [a.info.className],
  );

  late final Map<String, List<GraphAction>> _byMixin = _group(
    (a) => a.info.mixins,
  );

  Map<String, List<GraphAction>> _group(
    Iterable<String> Function(GraphAction) keysOf,
  ) {
    final out = <String, List<GraphAction>>{};
    for (final a in all) {
      // Once per key, however the source spells it: an action belongs to a
      // group, it is not counted per mention.
      for (final key in {...keysOf(a)}) {
        out.putIfAbsent(key, () => []).add(a);
      }
    }
    return out;
  }
}
