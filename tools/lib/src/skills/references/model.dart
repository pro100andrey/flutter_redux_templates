/// A model or an enum in the `models` package.
const modelReference = '''
# A model or an enum

- `frx add-model` writes `factory Task({required int id})` and stops. **The
  fields are yours to add**, by hand, in the factory it wrote — `add-field` is
  for a slice's state class and refuses a model. Then run `build_runner` in
  `models`, or nothing compiles: a freezed model is half generated.
- `-c <case>` twice or more makes it a sealed union with one factory per case.
  Three answers as three cases beat a nullable field with a flag beside it.
- Both write into the `models` package. A package that wants to name the type
  needs `models` in its own `pubspec.yaml`: `ui` never has it, and `app` does not
  out of the box.
''';
