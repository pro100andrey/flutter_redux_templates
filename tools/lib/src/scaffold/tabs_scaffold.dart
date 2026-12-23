import '../model/page_artifact.dart';
import '../workspace/material_library.dart';

/// The shell page for a tab flow: a `@RoutePage()` widget hosting auto_route's
/// `AutoTabsScaffold` with a bottom navigation bar over the tab routes.
///
/// Lives in `app/lib/connectors/<name>_page_connector.dart` — it must be in the
/// `app` package because it references the generated tab route classes
/// (`HomeRoute`, …), which live in `app_router.gr.dart`.
///
/// Takes the artifacts rather than the names, because the shell is the one
/// file that spells every tab's route: the router registers
/// [PageArtifact.routeType], and a shell that derived its own from a name
/// typed as `BasketPage` listed a `BasketPageRoute` nothing generates.
class TabsScaffold {
  const TabsScaffold(
    this.shell,
    this.tabs, {
    this.material = MaterialLibrary.standalone,
  });

  final PageArtifact shell;
  final List<PageArtifact> tabs;
  final MaterialLibrary material;

  String source() {
    final routes = tabs.map((t) => '${t.routeType}()').join(', ');
    final items = tabs
        .map(
          (t) =>
              'BottomNavigationBarItem(icon: Icon(Icons.circle_outlined), '
              "label: '${t.name.pascal}')",
        )
        .join(',\n');
    return '''
import 'package:auto_route/auto_route.dart';
import '${material.uri}';

import '../navigation/app_router.dart';

@RoutePage()
class ${shell.connectorClass} extends StatelessWidget {
  const ${shell.connectorClass}({super.key});

  @override
  Widget build(BuildContext context) => AutoTabsScaffold(
    routes: const [$routes],
    bottomNavigationBuilder: (_, tabsRouter) => BottomNavigationBar(
      currentIndex: tabsRouter.activeIndex,
      onTap: tabsRouter.setActiveIndex,
      items: const [
        $items,
      ],
    ),
  );
}
''';
  }
}
