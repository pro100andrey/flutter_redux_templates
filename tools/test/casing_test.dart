import 'package:test/test.dart';
import 'package:tools/src/util/casing.dart';

void main() {
  group('Casing.parse', () {
    test('normalizes every input form to the same words', () {
      for (final input in const [
        'user profile',
        'user_profile',
        'user-profile',
        'userProfile',
        'UserProfile',
        '  user   profile  ',
      ]) {
        final c = Casing.parse(input);
        expect(c.snake, 'user_profile', reason: input);
        expect(c.pascal, 'UserProfile', reason: input);
        expect(c.camel, 'userProfile', reason: input);
        expect(c.words, ['user', 'profile'], reason: input);
      }
    });

    test('single word', () {
      final c = Casing.parse('profile');
      expect(c.snake, 'profile');
      expect(c.pascal, 'Profile');
      expect(c.camel, 'profile');
    });

    test('title is the words capitalised and spaced', () {
      expect(Casing.parse('acme_crm').title, 'Acme Crm');
      expect(Casing.parse('oauth2_app').title, 'Oauth2 App');
    });

    test('digits are kept but a name cannot start with one', () {
      expect(Casing.parse('oauth2').snake, 'oauth2');
      expect(() => Casing.parse('2fa'), throwsFormatException);
    });

    test('rejects injectable / empty names', () {
      for (final bad in const ['', '  ', r'a$b', 'a.b', 'a/b', "a'b", 'a;b']) {
        expect(() => Casing.parse(bad), throwsFormatException, reason: bad);
      }
    });
  });

  group('Casing.withoutTrailing', () {
    List<String>? strip(String name, List<String> suffix) =>
        Casing.parse(name).withoutTrailing(suffix)?.words;

    test('drops a trailing run of words', () {
      expect(strip('pin_form_field', ['form', 'field']), ['pin']);
      expect(strip('archive_task_action', ['action']), ['archive', 'task']);
    });

    test('is null when the words do not end in it', () {
      expect(strip('pin_field', ['form', 'field']), isNull);
      expect(strip('actions_list', ['action']), isNull);
      expect(strip('pin', const []), isNull);
    });

    test('is null rather than empty when the suffix is the whole name', () {
      // Stripped to no words there is nothing left to name a class after.
      expect(strip('action', ['action']), isNull);
      expect(strip('form_field', ['form', 'field']), isNull);
    });
  });
}
