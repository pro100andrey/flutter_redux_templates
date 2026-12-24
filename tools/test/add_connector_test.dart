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

  test('a widget that takes nothing is built as it is', () async {
    final source = await connect(widget('const Notice({super.key});'));
    expect(source, contains('builder: (context, vm) => const Notice(),'));
    expect(source, contains('_Vm() : super(equals: const [])'));
    expect(source, isNot(contains('TODO')));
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
