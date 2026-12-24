import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';

import 'source_index.dart';

/// The names [files] give to function types: `typedef OnPick = void
/// Function(String)`, in either spelling a typedef has.
///
/// What a name cannot say of itself. `VmField.isCallback` knows Flutter's
/// callbacks by how they are called, and a project calls its own whatever it
/// likes.
///
/// Text first, so a file without a typedef — nearly all of them — is read and
/// not parsed.
Set<String> functionTypesIn(Iterable<File> files) => {
  for (final file in files)
    if (sourceIndex.unitIf(file, (s) => s.contains('typedef '))
        case final unit?)
      for (final declaration in unit.declarations)
        if (declaration
            case GenericTypeAlias(type: GenericFunctionType(), :final name) ||
                FunctionTypeAlias(:final name))
          name.lexeme,
};
