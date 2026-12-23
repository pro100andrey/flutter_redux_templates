/// Constructors and the fields they set, in either spelling Dart has:
///
/// ```dart
/// class Item { const Item({required this.id}); final int id; }
/// class const Item({required final int id});
/// ```
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

/// A constructor as a reader of its fields needs it.
///
/// `inHeader` is the second spelling, where the parameter is the field's
/// declaration as well.
typedef FieldConstructor = ({
  FormalParameterList parameters,
  List<ConstructorInitializer> initializers,
  bool inHeader,
});

/// The generative constructors of [cls], the header's first.
Iterable<FieldConstructor> generativeConstructorsOf(
  ClassDeclaration cls, {
  bool named = true,
}) sync* {
  if (cls.namePart case final PrimaryConstructorDeclaration header
      when named || header.constructorName == null) {
    yield (
      parameters: header.formalParameters,
      initializers: header.body?.initializers ?? const [],
      inHeader: true,
    );
  }
  for (final c in cls.body.members.whereType<ConstructorDeclaration>()) {
    if (c.factoryKeyword == null && (named || c.name == null)) {
      yield (
        parameters: c.parameters,
        initializers: c.initializers,
        inHeader: false,
      );
    }
  }
}

/// Whether [param] sets a field: `this.x`, or `final T x` in a class header.
bool setsField(FormalParameter param) =>
    param is FieldFormalParameter || declaresFieldIn(param);

/// Whether [param] declares the field it sets — `final` or `var` on a
/// parameter, which only a class header may write.
bool declaresFieldIn(FormalParameter param) =>
    param is RegularFormalParameter &&
    switch (param.constFinalOrVarKeyword?.keyword) {
      Keyword.FINAL || Keyword.VAR => true,
      _ => false,
    };
