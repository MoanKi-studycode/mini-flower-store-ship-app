import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flower_ship_app/core/firebase/firestore_constants.dart';
import 'package:flower_ship_app/core/models/family_member.dart';
import 'package:flower_ship_app/features/auth/data/auth_failure.dart';
import 'package:flower_ship_app/features/auth/data/fcm_token_manager.dart';
import 'package:flower_ship_app/features/auth/data/phone_auth_mapper.dart';
import 'package:flutter/foundation.dart';

/// Fetches a [FamilyMember] profile document by [uid] (`null` if not found).
typedef FetchFamilyMemberCallback = Future<FamilyMember?> Function(String uid);

/// Handles family member phone/password authentication (`<phone>@shop.local`),
/// `family_members/{uid}.isActive` verification, and FCM token/topic setup.
class AuthRepository {
  AuthRepository({
    required FirebaseAuth firebaseAuth,
    FirebaseFirestore? firestore,
    required FcmTokenManager fcmTokenManager,
    FetchFamilyMemberCallback? fetchFamilyMember,
  }) : _firebaseAuth = firebaseAuth,
       _firestore = firestore,
       _fcmTokenManager = fcmTokenManager,
       _customFetchFamilyMember = fetchFamilyMember;

  final FirebaseAuth _firebaseAuth;
  final FirebaseFirestore? _firestore;
  final FcmTokenManager _fcmTokenManager;
  final FetchFamilyMemberCallback? _customFetchFamilyMember;

  /// Signs in with a Vietnamese phone number and password.
  ///
  /// 1. Normalizes [rawPhone] and maps it to `<phone>@shop.local`.
  /// 2. Authenticates via Firebase Auth email/password.
  /// 3. Loads `family_members/{uid}` and enforces `isActive == true`. If the
  ///    profile is missing or inactive, immediately signs out and throws
  ///    [AuthFailure].
  /// 4. Registers the device's FCM token (`onTokenRefresh` + `family_shippers`).
  Future<FamilyMember> signInWithPhoneAndPassword({
    required String rawPhone,
    required String password,
  }) async {
    final email = mapPhoneToShopEmail(rawPhone);
    if (email == null) {
      throw const AuthFailure(
        AuthFailureCode.invalidPhone,
        'Số điện thoại không hợp lệ. Vui lòng nhập số điện thoại Việt Nam (vd: 0905111222).',
      );
    }

    if (password.isEmpty) {
      throw const AuthFailure(
        AuthFailureCode.emptyPassword,
        'Vui lòng nhập mật khẩu.',
      );
    }

    final UserCredential credential;
    try {
      credential = await _firebaseAuth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
    } on FirebaseAuthException catch (error) {
      throw AuthFailure.fromFirebaseAuthException(error);
    } catch (_) {
      throw const AuthFailure(
        AuthFailureCode.unknown,
        'Không thể kết nối máy chủ đăng nhập. Vui lòng thử lại.',
      );
    }

    final uid = credential.user?.uid;
    if (uid == null || uid.trim().isEmpty) {
      await _safeSignOutAuth();
      throw const AuthFailure(
        AuthFailureCode.unknown,
        'Không lấy được thông tin tài khoản sau khi đăng nhập.',
      );
    }

    final FamilyMember? member;
    try {
      member = await fetchFamilyMember(uid);
    } catch (_) {
      await _safeSignOutAuth();
      throw const AuthFailure(
        AuthFailureCode.networkError,
        'Không thể kiểm tra hồ sơ thành viên gia đình. Vui lòng kiểm tra mạng và thử lại.',
      );
    }

    if (member == null) {
      await _safeSignOutAuth();
      throw const AuthFailure(
        AuthFailureCode.memberProfileNotFound,
        'Tài khoản chưa được thêm vào danh sách thành viên gia đình.',
      );
    }

    if (!member.isActive) {
      await _safeSignOutAuth();
      throw const AuthFailure(
        AuthFailureCode.accountInactive,
        'Tài khoản này đã bị tạm khóa. Vui lòng liên hệ quản lý tiệm hoa.',
      );
    }

    final syncedToken = await _fcmTokenManager.registerForMember(member.uid);
    return syncedToken != null && syncedToken.isNotEmpty
        ? member.copyWith(fcmToken: syncedToken)
        : member;
  }

  /// Verifies an already-signed-in session on app restart and re-syncs FCM.
  ///
  /// Returns `null` if no user is signed in. Signs out and throws
  /// [AuthFailure] if the member was deactivated (`isActive == false`) or
  /// removed from `family_members`.
  Future<FamilyMember?> verifyActiveSessionAndSyncFcm() async {
    final user = _firebaseAuth.currentUser;
    if (user == null) {
      return null;
    }

    final member = await fetchFamilyMember(user.uid);
    if (member == null) {
      await signOut();
      throw const AuthFailure(
        AuthFailureCode.memberProfileNotFound,
        'Tài khoản chưa được thêm vào danh sách thành viên gia đình.',
      );
    }
    if (!member.isActive) {
      await signOut();
      throw const AuthFailure(
        AuthFailureCode.accountInactive,
        'Tài khoản này đã bị tạm khóa. Vui lòng liên hệ quản lý tiệm hoa.',
      );
    }

    final syncedToken = await _fcmTokenManager.registerForMember(member.uid);
    return syncedToken != null && syncedToken.isNotEmpty
        ? member.copyWith(fcmToken: syncedToken)
        : member;
  }

  /// Fetches `family_members/{uid}` or returns `null` when missing.
  Future<FamilyMember?> fetchFamilyMember(String uid) async {
    final customFetch = _customFetchFamilyMember;
    if (customFetch != null) {
      return customFetch(uid);
    }

    final firestore = _firestore ?? FirebaseFirestore.instance;
    final doc = await firestore
        .collection(FirestoreCollections.familyMembers)
        .doc(uid)
        .get();
    if (!doc.exists || doc.data() == null) {
      return null;
    }
    return FamilyMember.fromFirestore(doc);
  }

  /// Clears FCM subscription/token (best-effort) and signs out Firebase Auth.
  Future<void> signOut() async {
    final uid = _firebaseAuth.currentUser?.uid;
    await _fcmTokenManager.clearOnSignOut(uid);
    await _safeSignOutAuth();
  }

  Future<void> _safeSignOutAuth() async {
    try {
      await _firebaseAuth.signOut();
    } catch (error) {
      debugPrint('AuthRepository: signOut failed: $error');
    }
  }
}
