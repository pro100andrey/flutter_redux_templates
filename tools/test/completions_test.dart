import 'package:test/test.dart';

import 'support/in_process.dart';

void main() {
  // install.sh up to 0.3.7 put `eval "$(frx completions zsh)"` into the user's
  // profile, where it still is after an upgrade.
  for (final shell in ['bash', 'zsh', 'fish']) {
    test('a profile that still asks for $shell completions gets nothing, and '
        'no error', () async {
      final res = await runInProcessBare(['completions', shell]);
      expect(res, (exitCode: 0, stdout: '', stderr: ''));
    });
  }
}
