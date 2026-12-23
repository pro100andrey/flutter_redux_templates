import 'package:path/path.dart' as p;

/// [path], a platform path, with `/` between its parts whatever the platform's
/// separator is.
///
/// For every path that leaves the machine it was computed on or is read as a
/// URI: an import, a `package:` URI, a diff header, a generated doc or
/// contract. On Windows `p.relative` answers `app\lib\x.dart`, which is a
/// valid path there and nothing a Dart import, a patch tool or a clone on
/// another machine reads as the same file.
String posixPath(String path) => p.posix.joinAll(p.split(path));
