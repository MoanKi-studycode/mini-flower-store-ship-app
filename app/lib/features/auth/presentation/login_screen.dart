import 'dart:async';

import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flower_ship_app/core/zalo/zalo.dart';
import 'package:flower_ship_app/features/auth/data/phone_auth_mapper.dart';
import 'package:flower_ship_app/features/auth/presentation/auth_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Elder-friendly Auth screen using Vietnamese phone number + password
/// (automatically mapped to `<phone>@shop.local`).
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordFocusNode = FocusNode();

  bool _obscurePassword = true;

  @override
  void dispose() {
    _phoneController.dispose();
    _passwordController.dispose();
    _passwordFocusNode.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    FocusScope.of(context).unfocus();
    final isValid = _formKey.currentState?.validate() ?? false;
    if (!isValid) {
      return;
    }

    await ref.read(loginControllerProvider.notifier).signIn(
      rawPhone: _phoneController.text,
      password: _passwordController.text,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final colorScheme = theme.colorScheme;
    final loginState = ref.watch(loginControllerProvider);
    final hasPendingZaloShare = ref.watch(
      pendingZaloShareProvider.select((payload) => payload != null),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Đăng nhập')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Icon(
                      Icons.local_florist_rounded,
                      size: 64,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Giao Hoa Gia Đình',
                      style: textTheme.headlineSmall,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Nhập số điện thoại và mật khẩu tiệm hoa để bắt đầu nhận và giao đơn.',
                      style: textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),
                    if (hasPendingZaloShare) ...<Widget>[
                      Container(
                        key: const Key('login_pending_zalo_banner'),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE8F5E9),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: colorScheme.primary,
                            width: 1.4,
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.share_location_rounded,
                              color: colorScheme.primary,
                              size: 26,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Đã nhận tin nhắn từ Zalo — vui lòng đăng nhập để tự động điền đơn hoa.',
                                style: textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (loginState.errorMessage != null) ...<Widget>[
                      _AuthErrorBanner(message: loginState.errorMessage!),
                      const SizedBox(height: 16),
                    ],
                    TextFormField(
                      key: const Key('login_phone_field'),
                      controller: _phoneController,
                      enabled: !loginState.isSubmitting,
                      keyboardType: TextInputType.phone,
                      textInputAction: TextInputAction.next,
                      autofillHints: const <String>[
                        AutofillHints.telephoneNumber,
                      ],
                      style: textTheme.bodyLarge,
                      decoration: const InputDecoration(
                        labelText: 'Số điện thoại',
                        hintText: 'Ví dụ: 0905111222',
                        prefixIcon: Icon(Icons.phone_rounded),
                      ),
                      onChanged: (_) => ref
                          .read(loginControllerProvider.notifier)
                          .clearError(),
                      onFieldSubmitted: (_) => _passwordFocusNode.requestFocus(),
                      validator: (value) {
                        if (normalizeLoginPhone(value ?? '') == null) {
                          return 'Vui lòng nhập đúng số điện thoại Việt Nam (vd: 0905111222).';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      key: const Key('login_password_field'),
                      controller: _passwordController,
                      focusNode: _passwordFocusNode,
                      enabled: !loginState.isSubmitting,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.done,
                      autofillHints: const <String>[AutofillHints.password],
                      style: textTheme.bodyLarge,
                      decoration: InputDecoration(
                        labelText: 'Mật khẩu',
                        hintText: 'Nhập mật khẩu gia đình',
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          key: const Key('login_toggle_password_visibility'),
                          tooltip: _obscurePassword
                              ? 'Hiện mật khẩu'
                              : 'Ẩn mật khẩu',
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_rounded
                                : Icons.visibility_off_rounded,
                          ),
                          onPressed: () {
                            setState(() {
                              _obscurePassword = !_obscurePassword;
                            });
                          },
                        ),
                      ),
                      onChanged: (_) => ref
                          .read(loginControllerProvider.notifier)
                          .clearError(),
                      onFieldSubmitted: (_) {
                        if (!loginState.isSubmitting) {
                          unawaited(_handleSubmit());
                        }
                      },
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return 'Vui lòng nhập mật khẩu.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 24),
                    FilledButton(
                      key: const Key('login_submit_button'),
                      onPressed: loginState.isSubmitting ? null : _handleSubmit,
                      child: loginState.isSubmitting
                          ? const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: Colors.white,
                                  ),
                                ),
                                SizedBox(width: 12),
                                Text('Đang đăng nhập...'),
                              ],
                            )
                          : const Text('Đăng nhập tài khoản'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AuthErrorBanner extends StatelessWidget {
  const _AuthErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    const alertColors = FlowerTypeColors.urgentAlertSoft;

    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('login_error_banner'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: alertColors.background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: alertColors.border, width: 1.5),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              Icons.error_outline_rounded,
              color: alertColors.foreground,
              size: 26,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                message,
                style: textTheme.bodyMedium?.copyWith(
                  color: alertColors.foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
