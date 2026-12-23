import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/graph/graph_model.dart';

/// The README's graph schema must name every node and edge kind, and no other.
///
/// `frx graph --json` spells a kind by its enum name, the editor reads the
/// kinds out of the generated contract, and the README's diagram and edge
/// table are typed by hand. They had drifted: the prose said "seven kinds of
/// edge" beside a table of eight, and the `field` kind the orphan list names
/// was in neither. This reads the section the way `readme_command_map_test`
/// reads the command map.
///
/// Only the schema is checked — the mermaid diagram's nodes and edge labels
/// and the edge table's rows — because that is where the README claims to be
/// the whole of it.
void main() {
  final readme = File(
    p.join(Directory.current.absolute.path, 'README.md'),
  ).readAsStringSync();

  const heading = '### The whole app as one graph';
  final start = readme.indexOf(heading);
  final end = start < 0 ? -1 : readme.indexOf('\n### ', start + 1);
  final section = start < 0
      ? ''
      : readme.substring(start, end < 0 ? readme.length : end);

  final diagramStart = section.indexOf('```mermaid');
  final diagramEnd = diagramStart < 0
      ? -1
      : section.indexOf('```', diagramStart + 3);
  final diagram = diagramEnd < 0
      ? ''
      : section.substring(diagramStart, diagramEnd);

  final nodeKinds = {for (final k in NodeKind.values) k.name};
  final edgeKinds = {for (final k in EdgeKind.values) k.name};

  test('the README has the graph section and its diagram', () {
    expect(start, greaterThanOrEqualTo(0), reason: 'no "$heading"');
    expect(diagram, isNotEmpty, reason: 'no mermaid diagram under "$heading"');
  });

  test('the diagram declares one node per node kind', () {
    // `    substate["substate"]`, `    field(["field"])`
    final declared = {
      for (final m in RegExp(
        r'^\s+(\w+)[\[(]',
        multiLine: true,
      ).allMatches(diagram))
        m.group(1)!,
    };
    expect(
      nodeKinds.difference(declared),
      isEmpty,
      reason: 'a node kind is missing from the README graph schema',
    );
    expect(
      declared.difference(nodeKinds),
      isEmpty,
      reason: 'the README graph schema names a node kind frx does not have',
    );
  });

  test('the diagram labels its arrows with the edge kinds', () {
    // `    action -->|writes| substate`
    final labelled = {
      for (final m in RegExp(r'-->\|(\w+)\|').allMatches(diagram)) m.group(1)!,
    };
    expect(
      edgeKinds.difference(labelled),
      isEmpty,
      reason: 'an edge kind is missing from the README graph diagram',
    );
    expect(
      labelled.difference(edgeKinds),
      isEmpty,
      reason: 'the README graph diagram names an edge kind frx does not have',
    );
  });

  test('the edge table has one row per edge kind', () {
    // `| \`writes\` | action → substate | … |`
    final rows = [
      for (final m in RegExp(
        r'^\| `(\w+)` \|',
        multiLine: true,
      ).allMatches(section.substring(diagramEnd < 0 ? 0 : diagramEnd)))
        m.group(1)!,
    ];
    expect(rows, isNotEmpty, reason: 'the edge table did not parse');
    expect(
      rows.toSet(),
      edgeKinds,
      reason: 'the README edge table must list exactly the edge kinds',
    );
    expect(rows.length, rows.toSet().length, reason: 'a row is repeated');
  });
}
