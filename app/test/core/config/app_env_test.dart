import 'package:flower_ship_app/core/config/app_env.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppEnv', () {
    test('returns trimmed GOONG_API_KEY when provided', () {
      const env = AppEnv.forTesting(goongApiKey: '  goong-test-key-123  ');

      expect(env.hasGoongApiKey, isTrue);
      expect(env.goongApiKey, 'goong-test-key-123');
      expect(env.requireGoongApiKey(), 'goong-test-key-123');
    });

    test('treats empty or whitespace-only GOONG_API_KEY as missing', () {
      const emptyEnv = AppEnv.forTesting(goongApiKey: '');
      const blankEnv = AppEnv.forTesting(goongApiKey: '   \t\n  ');

      expect(emptyEnv.hasGoongApiKey, isFalse);
      expect(emptyEnv.goongApiKey, isEmpty);
      expect(
        emptyEnv.requireGoongApiKey,
        throwsA(
          isA<MissingEnvVarException>().having(
            (e) => e.variableName,
            'variableName',
            'GOONG_API_KEY',
          ),
        ),
      );

      expect(blankEnv.hasGoongApiKey, isFalse);
      expect(blankEnv.requireGoongApiKey, throwsA(isA<MissingEnvVarException>()));
    });

    test('current environment defaults to empty when no dart-define is set', () {
      expect(AppEnv.current.goongApiKey, isEmpty);
      expect(AppEnv.current.hasGoongApiKey, isFalse);
    });

    test('MissingEnvVarException toString includes actionable dart-define hint', () {
      const exception = MissingEnvVarException('GOONG_API_KEY');
      expect(
        exception.toString(),
        contains('--dart-define=GOONG_API_KEY'),
      );
    });
  });
}
