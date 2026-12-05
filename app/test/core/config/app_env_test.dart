import 'package:flower_ship_app/core/config/app_env.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

    test('toString masks raw GOONG_API_KEY so secrets never leak into logs', () {
      const configured = AppEnv.forTesting(goongApiKey: 'secret-goong-xyz');
      const missing = AppEnv.forTesting(goongApiKey: '');

      expect(configured.toString(), isNot(contains('secret-goong-xyz')));
      expect(configured.toString(), 'AppEnv(hasGoongApiKey: true)');
      expect(missing.toString(), 'AppEnv(hasGoongApiKey: false)');
    });

    test('supports value equality based on normalized key', () {
      const a = AppEnv.forTesting(goongApiKey: 'key-1');
      const b = AppEnv.forTesting(goongApiKey: '  key-1  ');
      const c = AppEnv.forTesting(goongApiKey: 'key-2');

      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });

    test('appEnvProvider defaults to AppEnv.current and can be overridden', () {
      final defaultContainer = ProviderContainer();
      addTearDown(defaultContainer.dispose);
      expect(defaultContainer.read(appEnvProvider), equals(AppEnv.current));

      final overrideContainer = ProviderContainer(
        overrides: [
          appEnvProvider.overrideWithValue(
            const AppEnv.forTesting(goongApiKey: 'override-key'),
          ),
        ],
      );
      addTearDown(overrideContainer.dispose);
      expect(
        overrideContainer.read(appEnvProvider).requireGoongApiKey(),
        'override-key',
      );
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
