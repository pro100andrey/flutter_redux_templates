import 'references.dart';

/// One command's line in the skill's table: how the job sounds before the
/// command is known, and where the rest is written.
///
/// The authored half. The command itself — its name and its arguments — is read
/// off the `Command` object, so it cannot drift from the CLI. [need] is the
/// part that cannot be derived: a row is found by what somebody is about to do,
/// not by what the command is called.
class CommandRow {
  const CommandRow(this.need, [this.more]);

  final String need;

  /// What the command's help does not say — null when the help says it all.
  final Reference? more;
}

/// Every command an agent reaches for, in the order the table lists them.
///
/// `create`, `upgrade` and `update-skills` are absent on purpose: none of them
/// is reached for in the middle of a task. `skills_freshness_test` holds that
/// list, and fails for a command that is in neither.
const commandRows = <String, CommandRow>{
  'add-substate': CommandRow(
    'A new slice of state: a table of things, a search, or one value',
    Reference.state,
  ),
  'add-field': CommandRow(
    'One more field on a slice that exists, with its getter',
    Reference.state,
  ),
  'add-selector': CommandRow(
    'A value computed from state: a count, a filtered list, a flag',
    Reference.state,
  ),
  'add-action': CommandRow(
    'Something that changes state: a setter, a mutation, an async operation',
    Reference.action,
  ),
  'list-mixins': CommandRow(
    'Which action mixins imply or exclude which, before a second `--mixin`',
    Reference.action,
  ),
  'add-page': CommandRow(
    'A new screen, its connector and the route to it',
    Reference.screen,
  ),
  'add-tabs': CommandRow(
    'Several screens under one tab bar',
    Reference.screen,
  ),
  'add-nav': CommandRow(
    'A tap on one screen that opens another',
    Reference.screen,
  ),
  'add-connector': CommandRow(
    'A widget that exists, connected to the store',
    Reference.screen,
  ),
  'add-widget': CommandRow(
    'A reusable piece of UI: an input, a button, a tile, a container',
    Reference.widget,
  ),
  'list-widget-dirs': CommandRow(
    'Where widgets already live, before naming a folder for a new one',
    Reference.widget,
  ),
  'add-theme-extension': CommandRow(
    'Colours, sizes or spacing read off the theme',
  ),
  'add-model': CommandRow(
    'A data shape the app passes around, or a union of several cases',
    Reference.model,
  ),
  'add-enum': CommandRow(
    'A fixed set of values: a status, a priority, a mode',
    Reference.model,
  ),
  'add-service': CommandRow('A service, and what lets it reach the store'),
  'add-retrofit': CommandRow('An HTTP API client'),
  'add-package': CommandRow(
    'A package this project was made without',
    Reference.package,
  ),
  'rename': CommandRow(
    'Another name for a slice or a screen, everywhere it is used',
    Reference.remove,
  ),
  'remove': CommandRow(
    'Any artifact gone, with what registers it — never `rm`',
    Reference.remove,
  ),
  'which': CommandRow('What a class, a route or a field belongs to'),
  'flow': CommandRow(
    'What happens on a tap, and how the screens connect',
    Reference.inspect,
  ),
  'graph': CommandRow(
    'Who reads or changes this, and what breaks if it is touched',
    Reference.inspect,
  ),
  'check': CommandRow(
    'Whether a file just edited by hand is still wired',
    Reference.inspect,
  ),
  'doctor': CommandRow(
    'Whether the whole project is, before calling something done',
    Reference.inspect,
  ),
};
