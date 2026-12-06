import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Typed authentication failure categories for Vietnamese user-facing messages.
enum AuthFailureCode {
  invalidPhone,
  emptyPassword,
  invalidCredentials,
  memberProfileNotFound,
  accountInactive,
  networkError,
  tooManyRequests,
  unknown,
}

/// Domain exception raised by the Auth flow with elder-friendly Vietnamese copy.
@immutable
class AuthFailure implements Exception {
  const AuthFailure(this.code, this.message);

  factory AuthFailure.fromFirebaseAuthException(FirebaseAuthException error) {
    switch (error.code) {
      case 'invalid-credential':
      case 'wrong-password':
      case 'user-not-found':
      case 'invalid-email':
        return const AuthFailure(
          AuthFailureCode.invalidCredentials,
          'Số điện thoại hoặc mật khẩu chưa đúng. Vui lòng kiểm tra lại.',
        );
      case 'user-disabled':
        return const AuthFailure(
          AuthFailureCode.accountInactive,
          'Tài khoản này đã bị tạm khóa. Vui lòng liên hệ quản lý tiệm hoa.',
        );
      case 'network-request-failed':
        return const AuthFailure(
          AuthFailureCode.networkError,
          'Không có kết nối mạng. Vui lòng bật 4G hoặc Wi-Fi để đăng nhập.',
        );
      case 'too-many-requests':
        return const AuthFailure(
          AuthFailureCode.tooManyRequests,
          'Bạn đã thử đăng nhập sai quá nhiều lần. Vui lòng đợi ít phút rồi thử lại.',
        );
      default:
        return AuthFailure(
          AuthFailureCode.unknown,
          'Đăng nhập chưa thành công (${error.code}). Vui lòng thử lại.',
        );
    }
  }

  final AuthFailureCode code;
  final String message;

  @override
  String toString() => 'AuthFailure(${code.name}): $message';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AuthFailure &&
            code == other.code &&
            message == other.message;
  }

  @override
  int get hashCode => Object.hash(code, message);
}
