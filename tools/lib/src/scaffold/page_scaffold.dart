import '../model/page_artifact.dart';
import '../util/dart_names.dart';
import '../workspace/material_library.dart';
import 'artifact_templates.dart';

/// A typed route parameter, e.g. `(name: 'id', type: 'int')` → `/…/:id`.
typedef PageParam = ({String name, String type});

/// Produces the two source files for a new page: a dumb `StatelessWidget` in
/// the `ui` package and a `@RoutePage()` StoreConnector in the `app` package.
///
/// Plain string templates — pages and connectors are boring boilerplate whose
/// shape mirrors the hand-written connectors already in the repo, so matching
/// them verbatim matters more than structural generation. `dart format`
/// normalizes the output afterwards.
///
/// Every name in them is [artifact]'s: the scaffold writes the classes the
/// artifact says exist, into the files it says hold them, and derives none of
/// its own.
///
/// [params] become constructor fields on both the connector and the page (and
/// path params on the route); auto_route binds `/:id` to the `id` field by
/// name.
class PageScaffold {
  const PageScaffold(
    this.artifact, {
    this.params = const [],
    this.pageMaterial = MaterialLibrary.standalone,
    this.connectorMaterial = MaterialLibrary.standalone,
  });

  final PageArtifact artifact;
  final List<PageParam> params;

  /// What the page, in `ui`, and the connector, in `app`, import: two packages,
  /// each with its own pubspec.
  final MaterialLibrary pageMaterial;
  final MaterialLibrary connectorMaterial;

  /// What a param's name would sit beside: the members every widget has, and
  /// the names the two templates bind where a param is read.
  ///
  /// The connector passes each param on inside
  /// `builder: (context, vm) => …Page(id: id)`, so a param called `vm` hands
  /// the page the `_Vm`, and the page shows each one inside
  /// `build(BuildContext context)`, where `context` is not the field.
  static const Map<String, String> takenParams = {
    ...DartNames.widgetMembers,
    'vm': "the connector builder's view-model parameter",
    'context':
        "the BuildContext parameter of build() and of the connector's "
        'builder',
  };

  /// The page as a reader sees it — in its title and its placeholder.
  String get _title => artifact.name.pascal;

  String get _ctorParams =>
      params.map((p) => 'required this.${p.name}, ').join();
  String get _fields =>
      params.map((p) => '  final ${p.type} ${p.name};').join('\n');

  /// The dumb page — lives in `ui/lib/pages/<snake>_page.dart`, store-agnostic.
  String page() {
    final shown = params.map((p) => '${p.name}: \$${p.name}').join(', ');
    final body = params.isEmpty
        ? "const Center(child: Text('$_title — coming soon'))"
        : "Center(child: Text('$shown'))";
    return '''
import '${pageMaterial.uri}';

// TODO(frx): flesh out the $_title page. Keep it a dumb, store-agnostic
// widget — wire state in through ${artifact.connectorClass} (app package).
class ${artifact.pageClass} extends StatelessWidget {
  const ${artifact.pageClass}({$_ctorParams super.key});

$_fields

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('$_title')),
    body: $body,
  );
}
''';
  }

  /// The connector — lives in `app/lib/connectors/<snake>_page_connector.dart`.
  /// `@RoutePage()` makes auto_route generate the [PageArtifact.routeType]
  /// class. The empty `_Vm` is the seam to fill in as the page starts reading
  /// state.
  String connector() {
    final args = params.map((p) => '${p.name}: ${p.name}').join(', ');
    final pageCall = params.isEmpty
        ? 'const ${artifact.pageClass}()'
        : '${artifact.pageClass}($args)';
    return '''
import 'package:async_redux/async_redux.dart';
import 'package:auto_route/auto_route.dart';
import 'package:business/redux/app_state.dart';
import '${connectorMaterial.uri}';
import '${artifact.pageImport}';

@RoutePage()
class ${artifact.connectorClass} extends StatelessWidget {
  const ${artifact.connectorClass}({$_ctorParams super.key});

$_fields

${ArtifactTemplates.storeConnectorBuild(pageCall)}}
${ArtifactTemplates.viewModelSeam(artifact.connectorClass)}''';
  }
}
