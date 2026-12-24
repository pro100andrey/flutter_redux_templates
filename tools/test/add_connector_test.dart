import 'package:test/test.dart';
import 'package:tools/src/ast/source_index.dart';
import 'package:tools/src/ast/vm_reader.dart';
import 'package:tools/src/scaffold/widget_scaffold.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// What `add-connector` reads off the widget and writes into the connector.
///
/// Finding the widget is in `commands_test.dart`. Here it is found, and the
/// question is whether everything its constructor says has reached the `_Vm`,
/// `equals:` and the builder — and only that.
void main() {
  final fx = useFixture();

  /// The connector for `Notice`, a widget whose class is [cls].
  Future<String> connect(String cls, {String imports = ''}) async {
    fx.put('ui/lib/alerts/notice.dart', '''
import 'package:flutter/material.dart';
$imports
$cls
''');
    final r = await runInProcess(fx, ['add-connector', 'notice']);
    expect(r.exitCode, 0, reason: r.stderr);
    return fx.read('app/lib/connectors/notice_connector.dart');
  }

  /// [fields] and [constructor] as a widget; nothing reads its `build`.
  String widget(String constructor, [String fields = '']) =>
      '''
class Notice extends StatelessWidget {
  $constructor

$fields

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
''';

  test('what the widget takes is held, compared and passed on', () async {
    final source = await connect(
      widget(
        'const Notice(this.words, {required this.vm, required this.onClose, '
            'this.onRule, this.child, this.dense = false, super.key});',
        '''
  final String? words;
  final NoticeVm vm;
  final VoidCallback onClose;
  final void Function(int id)? onRule;
  final Widget? child;
  final bool dense;''',
      ),
    );

    expect(
      source,
      contains('''
    builder: (context, vm) => Notice(
      vm.words,
      vm: vm.notice,
      onClose: vm.onClose,
      onRule: vm.onRule,
      // TODO(frx): child, a widget to build here.
      // Left to its default: dense.
    ),
'''),
    );
    // Where each comes from is the one thing the widget does not say.
    expect(
      source,
      contains('''
  _Vm fromStore() => _Vm(
    // TODO(frx): words, read with a selector.
    // TODO(frx): notice, read with a selector.
    // TODO(frx): onClose, dispatching an action.
    // TODO(frx): onRule, dispatching an action.
  );
'''),
    );
    // No callback is compared; whether an optional one is there is seen.
    expect(source, contains('equals: [words, notice, onRule != null]'));
    expect(
      source,
      contains('''
  final String? words;
  final NoticeVm notice;
  final VoidCallback onClose;
  final void Function(int id)? onRule;
}
'''),
    );
    for (final name in ['words', 'notice', 'onClose', 'onRule']) {
      expect(source, contains('required this.$name'));
    }
  });

  test('what add-widget writes is connected without a doctor finding, in '
      'every kind', () async {
    for (final kind in WidgetKind.values) {
      final w = await runInProcess(fx, [
        'add-widget',
        '${kind.name} thing',
        '--dir',
        'things',
        '-k',
        kind.name,
      ]);
      expect(w.exitCode, 0, reason: w.stderr);
      final c = await runInProcess(fx, ['add-connector', '${kind.name} thing']);
      expect(c.exitCode, 0, reason: c.stderr);

      final file = fx.file(
        'app/lib/connectors/${kind.name}_thing_connector.dart',
      );
      expect(parseText(file.readAsStringSync()).declarations, hasLength(3));
      for (final vm in viewModelsOfFile(file)) {
        expect(vm.fieldsOutsideEquality, isEmpty, reason: kind.name);
      }
    }
    expect(
      fx.read('app/lib/connectors/field_thing_connector.dart'),
      allOf(
        contains('FieldThingFormField(vm: vm.fieldThing)'),
        contains('final FieldVm<String?> fieldThing;'),
        contains('equals: [fieldThing]'),
      ),
    );
    expect(
      fx.read('app/lib/connectors/action_thing_connector.dart'),
      contains('equals: [onPressed != null]'),
    );
  });

  test('a field called like the connector leaves `vm` its name', () async {
    final source = await connect(
      widget(
        'const Notice({required this.vm, required this.notice});',
        '  final NoticeVm vm;\n  final String notice;',
      ),
    );
    expect(source, contains('Notice(vm: vm.vm, notice: vm.notice)'));
  });

  group('the types of the fields are imported', () {
    test('from the file that declares them, wherever it is in ui', () async {
      fx
        ..put('ui/lib/alerts/models/tone.dart', 'enum Tone { calm, loud }\n')
        ..put('ui/lib/alerts/line.dart', 'final class LineVm {}\n')
        ..put('ui/lib/alerts/other.dart', 'final class OtherVm {}\n');
      final source = await connect(
        '''
final class NoticeVm {}

${widget('const Notice({required this.vm, required this.onTone, required this.lines, required this.other});', '''
  final NoticeVm vm;
  final ValueChanged<Tone> onTone;
  final IList<LineVm> lines;
  final OtherVm other;''')}''',
        imports: "import 'models/tone.dart';\nexport 'other.dart';",
      );
      final imports = [
        for (final line in source.split('\n'))
          if (line.startsWith('import ')) line.split("'")[1],
      ];
      expect(imports, [
        'package:async_redux/async_redux.dart',
        'package:business/redux/app_state.dart',
        'package:fast_immutable_collections/fast_immutable_collections.dart',
        'package:flutter/material.dart',
        'package:ui/alerts/line.dart',
        'package:ui/alerts/models/tone.dart',
        // `NoticeVm` is declared in it and `OtherVm` handed on by it.
        'package:ui/alerts/notice.dart',
      ]);
    });

    test('from the package the widget itself has it from', () async {
      // Nothing in `ui` declares `Photo`; the widget says where it is.
      fx
        ..put('camera/lib/camera.dart', "export 'src/photo.dart';\n")
        ..put('camera/lib/src/photo.dart', 'class Photo {}\n')
        ..put('tools_kit/lib/kit.dart', 'class Kit {}\n')
        ..put(
          '.dart_tool/package_config.json',
          '''
{"configVersion": 2, "packages": [
  {"name": "camera", "rootUri": "../camera", "packageUri": "lib/"},
  {"name": "kit", "rootUri": "../tools_kit", "packageUri": "lib/"}
]}
''',
        );
      final source = await connect(
        widget('const Notice({this.photo});', '  final Photo? photo;'),
        imports:
            "import 'package:camera/camera.dart';\n"
            "import 'package:kit/kit.dart';",
      );
      expect(source, contains("import 'package:camera/camera.dart';"));
      expect(source, isNot(contains('package:kit/')));
    });

    test('a parameter that writes its own type has it', () async {
      final source = await connect(
        widget('Notice({required String words}) : _words = words;', '''
  final String _words;'''),
      );
      expect(source, contains('final String words;'));
    });
  });

  group('every way a constructor is written', () {
    test('`const new`', () async {
      final source = await connect(
        widget(
          'const new({required this.words, super.key});',
          '  final String words;',
        ),
      );
      expect(source, contains('Notice(words: vm.words)'));
    });

    test('in the class header', () async {
      final source = await connect('''
class const Notice({required final String words, super.key})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Text(words);
}
''');
      expect(source, contains('Notice(words: vm.words)'));
      expect(source, contains('final String words;'));
    });

    test('a private field is passed by its public name', () async {
      final source = await connect(
        widget(
          'const Notice({required this._words});',
          '  final String _words;',
        ),
      );
      expect(source, contains('Notice(words: vm.words)'));
    });
  });

  group('a place is never filled with what belongs to the next one', () {
    test('a default before a value is given up', () async {
      final source = await connect(
        widget(
          "const Notice([this.title = '', this.subtitle, this.dense = false]);",
          '''
  final String title;
  final String? subtitle;
  final bool dense;''',
        ),
      );
      expect(
        source,
        contains('''
Notice(
      vm.title,
      vm.subtitle,
      // Left to its default: dense.
    )'''),
      );
    });

    test('what comes after a widget waits for it', () async {
      final source = await connect(
        widget(
          'const Notice(this.id, this.header, this.title, {this.onTap});',
          '''
  final int id;
  final Widget header;
  final String title;
  final VoidCallback? onTap;''',
        ),
      );
      expect(
        source,
        contains('''
Notice(
      vm.id,
      onTap: vm.onTap,
      // TODO(frx): header, a widget to build here, then vm.title.
    )'''),
      );
      expect(source, contains('final String title;'));
    });
  });

  test('what the superclass takes is not given a type nobody read', () async {
    final source = await connect('''
class Notice extends FormField<String> {
  Notice({required this.words, required super.validator, super.onSaved});

  final String words;
}
''');
    expect(
      source,
      contains('''
Notice(
      words: vm.words,
      // TODO(frx): validator, which its superclass takes.
      // Left to its default: onSaved.
    )'''),
    );
    expect(source, isNot(contains('dynamic')));
    expect(source, contains('equals: [words]'));
  });

  test('a callback is one by whatever name, for the audit too', () async {
    fx
      ..put('ui/lib/models/picks.dart', 'typedef void OnDrop(int id);\n')
      ..put('ui/lib/models/pair.dart', 'typedef Pair = (int, int);\n');
    final source = await connect(
      '''
typedef OnPick = void Function(String id);

${widget('const Notice({required this.onPick, this.onDrop, this.onSaved, this.load, required this.pair});', '''
  final OnPick onPick;
  final OnDrop? onDrop;
  final FormFieldSetter<String>? onSaved;
  final AsyncValueGetter<int>? load;
  final Pair pair;''')}''',
      imports: "import '../models/picks.dart';\nimport '../models/pair.dart';",
    );
    expect(
      source.replaceAll(RegExp(r'\s+'), ''),
      contains(
        RegExp(r'equals:\[onDrop!=null,onSaved!=null,load!=null,pair,?\]'),
      ),
    );
    final audit = await runInProcess(fx, ['doctor']);
    expect(audit.stdout, isNot(contains('_Vm.on')));
    expect(audit.stdout, isNot(contains('outside the equality')));
  });

  test('what builds a widget is written in the builder', () async {
    final source = await connect(
      widget('const Notice({required this.row, required this.head});', '''
  final Widget Function(int index) row;
  final WidgetBuilder head;'''),
    );
    expect(source, contains('// TODO(frx): row, a widget to build here.'));
    expect(source, contains('// TODO(frx): head, a widget to build here.'));
    expect(source, contains('_Vm fromStore() => _Vm();'));
  });

  test('the report says what is left, in the builder too', () async {
    Future<String> reportFor(String cls) async {
      fx.put('ui/lib/alerts/notice.dart', cls);
      final r = await runInProcess(fx, ['add-connector', 'notice', '--force']);
      expect(r.exitCode, 0, reason: r.stderr);
      return r.stdout;
    }

    final both = await reportFor(
      widget(
        'const Notice({required this.words, required this.child});',
        '  final String words;\n  final Widget child;',
      ),
    );
    expect(both, contains('Left to you, in fromStore: where words comes from'));
    expect(both, contains('Left to you, in the builder: child.'));
    expect(
      await reportFor(widget('const Notice.quiet();')),
      contains('Left to you, in the builder: what Notice takes.'),
    );
    expect(
      await reportFor(widget('const Notice({super.key});')),
      isNot(contains('Left to you')),
    );
  });

  test('a widget that takes nothing is built as it is', () async {
    final source = await connect(widget('const Notice({super.key});'));
    expect(source, contains('builder: (context, vm) => const Notice(),'));
    expect(source, contains('_Vm() : super(equals: const [])'));
    expect(source, isNot(contains('TODO')));
  });

  test('a widget left to its defaults is as constant as it was', () async {
    final source = await connect(
      widget('const Notice({this.dense = false});', '  final bool dense;'),
    );
    expect(source, contains('(context, vm) => const Notice(\n'));
  });

  test('a constructor that does not say it leaves the one TODO', () async {
    for (final cls in [
      // The caller fills in `T`, so no field can be typed from here.
      '''
class Notice<T> extends StatelessWidget {
  const Notice({required this.value, super.key});

  final T value;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
''',
      // Which of them to call is a choice.
      widget(
        'const Notice.quiet(this.words);\n  const Notice.loud(this.words);',
        '  final String words;',
      ),
    ]) {
      final source = await connect(cls);
      expect(source, contains('pass what Notice takes, from the _Vm'));
      expect(source, contains('_Vm fromStore() => _Vm();'));
      fx.file('app/lib/connectors/notice_connector.dart').deleteSync();
    }
  });
}
