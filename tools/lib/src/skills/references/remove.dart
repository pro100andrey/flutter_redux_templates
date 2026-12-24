/// Taking an artifact out, or giving it another name.
const removeReference = '''
# Removing and renaming

Both print the plan and touch nothing; `--apply` is what writes.

## `frx remove`

Reach for it instead of `rm`, which deletes the file you name and leaves the rest
of the set: a service's dispatcher, a model's `.freezed.dart` and `.g.dart`, a
slice's whole folder. The generated halves stop the package compiling, on a file
you never wrote.

- It takes a slice, a page, an action, a model or enum, a widget, a connector and
  a service, and detects which. Pass `--kind` when the name matches more than
  one, and `--state` when an action name is used under more than one slice. An
  ambiguous name exits 64 naming the flag that picks one.
- A **field** is never auto-detected: `--kind field` every time, plus `--state`
  unless one slice alone has a field of that name. It takes the factory
  parameter, the `Select…` getter and the `Set<Field>Action` together, where a
  hand edit leaves two of the three. A slice made with the default kind arrives
  carrying `value`, and this is how it leaves.
- A **selector** is asked for the same way, `--kind selector`, named as
  `frx graph` prints it (`selector:SelectTheme.mode`) or as `SelectTheme.mode`.
- Removing a field is **refused** while something still reads it — a computed
  getter on the state class, a hand-written selector over it. Rewrite those
  first: a selector body is yours to edit, so that is the end you start from.
  Actions that merely assign the field are named in the plan and left alone; fix
  them after.
- It does not rewrite the code that used the artifact, but names it: each file
  left importing, naming or reading what goes is a ⚠ warning in the plan (and in
  `--json`'s `warnings`), marked as what will not compile. Fixing those is yours;
  run the audit after.
- A theme extension and a Retrofit client have no kind yet; those two are still
  `rm` plus the audit.

## `frx rename`

A slice or a screen: files, classes and every wiring reference. Identifiers move
off the parse tree, so a name inside a persistence key survives untouched.

It rewrites only the packages that can see the artifact — the one declaring it
and every package that depends on that one, by pubspec. A same-named string or
class in a package that cannot import it is left alone, as it should be.
''';
