import 'dart:async';

import 'package:flower_ship_app/core/firebase/firebase_providers.dart';
import 'package:flower_ship_app/core/models/family_member.dart';
import 'package:flower_ship_app/features/auth/data/auth_failure.dart';
import 'package:flower_ship_app/features/auth/data/auth_repository.dart';
import 'package:flower_ship_app/features/auth/data/fcm_token_manager.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Immutable UI state for [LoginController] and [LoginScreen].
@immutable
class LoginState {
  const LoginState({
    this.isSubmitting = false,
    this.errorMessage,
    this.member,
  });

  final bool isSubmitting;
  final String? errorMessage;
  final FamilyMember? member;

  LoginState copyWith({
    bool? isSubmitting,
    String? errorMessage,
    bool clearError = false,
    FamilyMember? member,
    bool clearMember = false,
  }) {
    return LoginState(
      isSubmitting: isSubmitting ?? this.isSubmitting,
      errorMessage:
          clearError ? null : (errorMessage ?? this.errorMessage),
      member: clearMember ? null : (member ?? this.member),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is LoginState &&
            isSubmitting == other.isSubmitting &&
            errorMessage == other.errorMessage &&
            member == other.member;
  }

  @override
  int get hashCode => Object.hash(isSubmitting, errorMessage, member);
}

/// Riverpod provider for [FcmTokenManager], disposing listeners automatically.
final fcmTokenManagerProvider = Provider<FcmTokenManager>((ref) {
  final manager = FcmTokenManager(
    messaging: ref.watch(firebaseMessagingProvider),
    firestore: ref.watch(firebaseFirestoreProvider),
  );
  ref.onDispose(() {
    unawaited(manager.dispose());
  });
  return manager;
});

/// Riverpod provider for [AuthRepository]. Override in tests with a mock.
final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    firebaseAuth: ref.watch(firebaseAuthProvider),
    firestore: ref.watch(firebaseFirestoreProvider),
    fcmTokenManager: ref.watch(fcmTokenManagerProvider),
  );
});

/// Controller coordinating phone/password sign-in, `isActive` validation,
/// and FCM registration from [LoginScreen].
class LoginController extends Notifier<LoginState> {
  @override
  LoginState build() => const LoginState();

  /// Attempts to sign in with [rawPhone] and [password].
  ///
  /// Returns the verified active [FamilyMember] on success, or `null` when
  /// validation or authentication fails (with [LoginState.errorMessage] set).
  Future<FamilyMember?> signIn({
    required String rawPhone,
    required String password,
  }) async {
    if (state.isSubmitting) {
      return null;
    }

    state = state.copyWith(
      isSubmitting: true,
      clearError: true,
    );

    try {
      final repo = ref.read(authRepositoryProvider);
      final member = await repo.signInWithPhoneAndPassword(
        rawPhone: rawPhone,
        password: password,
      );
      state = LoginState(isSubmitting: false, member: member);
      return member;
    } on AuthFailure catch (failure) {
      state = LoginState(
        isSubmitting: false,
        errorMessage: failure.message,
      );
      return null;
    } catch (_) {
      state = const LoginState(
        isSubmitting: false,
        errorMessage: 'Đăng nhập chưa thành công. Vui lòng thử lại.',
      );
      return null;
    }
  }

  /// Signs out the current family member and resets login state.
  Future<void> signOut() async {
    final repo = ref.read(authRepositoryProvider);
    await repo.signOut();
    state = const LoginState();
  }

  /// Clears any visible error banner when the user edits their inputs.
  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
    }
  }
}

/// Riverpod notifier provider for [LoginController].
final loginControllerProvider = NotifierProvider<LoginController, LoginState>(
  LoginController.new,
);
