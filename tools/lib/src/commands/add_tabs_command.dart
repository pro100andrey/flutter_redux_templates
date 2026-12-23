import 'package:args/args.dart';

import '../engine/build_step.dart';
import '../engine/changeset.dart';
import '../model/page_artifact.dart';
import '../routing/routes_source.dart';
import '../scaffold/page_scaffold.dart';
import '../scaffold/tabs_scaffold.dart';
import '../workspace/frx_workspace.dart';
import '../workspace/material_library.dart';
import 'wiring.dart';
import 'writing_command.dart';

/// Scaffolds a tab flow: a shell page hosting `AutoTabsScaffold` over N tab
/// pages, and a nested `AutoRoute` (shell + children) wired into `AppRouter`.
class AddTabsCommand extends WritingCommand {
  @override
  String get name => 'add-tabs';

  @override
  String get description =>
      'Scaffold an AutoTabsScaffold shell + tab pages and wire the nested '
      'route.';

  @override
  String get invocation => 'frx add-tabs <name> --tab <t1> --tab <t2> …';

  @override
  List<String> get aliases => ['at'];

  @override
  WriteFlags get flags => const WriteFlags(buildRunner: true);

  @override
  void describeArgs(ArgParser parser) {
    parser.addMultiOption(
      'tab',
      abbr: 't',
      help: 'A tab page name (repeatable, ≥2), e.g. -t home -t profile.',
    );
  }

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async {
    // See [PageArtifact], which owns the stemming — the shell and each tab
    // take either spelling, and neither is stemmed here.
    final typed = requireName(results);
    final tabArgs = results['tab'] as List<String>;
    if (tabArgs.length < 2) {
      usageException('Provide at least two --tab options.');
    }

    final tabs = requireCasings(tabArgs, what: 'tab');

    final source = RoutesSource.of(repo);

    final shell = PageArtifact(typed);
    final shellRoute = shell.routeType;
    final shellPath = shell.defaultPath;
    // The artifacts, not the arguments, for everything below — the scaffolders
    // included, which take nothing else. A tab typed as `BasketPage` is the
    // `Basket` page: its class, its file, its route and the shell's entry for
    // it are all read off the one artifact, so none can be spelled from the
    // raw name while another is spelled from the stem.
    final tabArtifacts = [for (final tab in tabs) PageArtifact(tab)];
    _refuseRepeats(shell, tabArtifacts);

    // Files: a page + @RoutePage() connector per tab, plus the shell connector.
    final pageMaterial = MaterialLibrary.of(repo.uiLib.parent);
    final connectorMaterial = MaterialLibrary.of(repo.appLib.parent);
    final files = <String, String>{};
    for (final a in tabArtifacts) {
      final scaffold = PageScaffold(
        a,
        pageMaterial: pageMaterial,
        connectorMaterial: connectorMaterial,
      );
      files[a.pageFile(source.pagesDir).path] = scaffold.page();
      files[a.connectorFile(source.connectorsDir).path] = scaffold.connector();
    }
    files[shell.connectorFile(source.connectorsDir).path] = TabsScaffold(
      shell,
      tabArtifacts,
      material: connectorMaterial,
    ).source();

    final wire = source.wireTabsRoute(
      shellRoute: shellRoute,
      connectorImports: [
        shell.connectorImport,
        for (final a in tabArtifacts) a.connectorImport,
      ],
      path: shellPath,
      tabs: [
        for (final a in tabArtifacts)
          (route: a.routeType, path: a.name.words.join('-')),
      ],
    );

    final wiring = [
      Wiring.of(
        'Router',
        source.file,
        wire,
        skipped: 'route $shellRoute already registered — wiring skipped.',
      ),
    ];

    return WritePlan(
      changes: Changeset([
        for (final entry in files.entries) WriteFile(entry.key, entry.value),
        ...wiring.edits,
      ]),
      header:
          'Tabs "${shell.name.pascal}"  '
          '(route: $shellRoute, path: $shellPath, '
          'tabs: ${tabArtifacts.map((t) => t.name.pascal).join(', ')})',
      narrate: wiring.narrate,
      build: BuildStep.build(
        source.appPackageRoot.path,
        nextHint: 'generate the route classes',
      ),
    );
  }

  /// Refuses a tab that is the shell or another tab, once stemmed.
  ///
  /// Each is a page with its own connector file, and the files are keyed by
  /// path: a tab named like the shell had its connector replaced by the
  /// shell's, which then listed its own route as one of its tabs and was
  /// nested inside itself — clean to the analyzer and to `doctor`, broken the
  /// first time it was pushed. Two tabs of one name are one page listed twice.
  void _refuseRepeats(PageArtifact shell, List<PageArtifact> tabs) {
    final seen = {shell.name.snake};
    for (final tab in tabs) {
      if (!seen.add(tab.name.snake)) {
        usageException(
          tab.name.snake == shell.name.snake
              ? 'The tab "${tab.name.pascal}" is the shell itself. Give the '
                    'shell and each tab its own name.'
              : 'The tab "${tab.name.pascal}" is given twice. Give each tab '
                    'its own name.',
        );
      }
    }
  }
}
