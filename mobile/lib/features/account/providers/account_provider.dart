import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/auth/auth_service.dart';
import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/data/repositories/account_repository.dart';
import 'package:routewise/features/destination/providers/destination_provider.dart';
import 'package:routewise/features/journey/providers/journey_provider.dart';
import 'package:routewise/features/preferences/providers/preferences_provider.dart';

@immutable
class AccountState {
  const AccountState({
    this.session = const AuthSession.guest(),
    this.policyVersion = '2026-01',
    this.consentAccepted = false,
    this.isBusy = false,
    this.statusMessage,
    this.errorMessage,
  });

  final AuthSession session;
  final String policyVersion;
  final bool consentAccepted;
  final bool isBusy;
  final String? statusMessage;
  final String? errorMessage;

  AccountState copyWith({
    AuthSession? session,
    String? policyVersion,
    bool? consentAccepted,
    bool? isBusy,
    String? statusMessage,
    bool clearStatus = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AccountState(
      session: session ?? this.session,
      policyVersion: policyVersion ?? this.policyVersion,
      consentAccepted: consentAccepted ?? this.consentAccepted,
      isBusy: isBusy ?? this.isBusy,
      statusMessage: clearStatus ? null : (statusMessage ?? this.statusMessage),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class AccountNotifier extends StateNotifier<AccountState> {
  AccountNotifier(this._ref, this._authService, this._repository)
    : super(const AccountState());

  final Ref _ref;
  final AuthService _authService;
  final AccountRepository _repository;

  Future<void> signInWithGoogle() async {
    state = state.copyWith(isBusy: true, clearError: true, clearStatus: true);
    final res = await _authService.signInWithGoogle();
    if (!mounted) return;
    if (res.session != null) {
      state = state.copyWith(
        session: res.session,
        isBusy: false,
        statusMessage: 'Signed in as ${res.session!.displayName ?? 'User'}.',
      );
    } else {
      state = state.copyWith(
        isBusy: false,
        errorMessage: res.error ?? 'Sign-in cancelled.',
      );
    }
  }

  Future<void> signOut() async {
    state = state.copyWith(isBusy: true, clearError: true, clearStatus: true);
    await _authService.signOut();
    if (!mounted) return;
    state = state.copyWith(
      session: const AuthSession.guest(),
      isBusy: false,
      statusMessage: 'Signed out. Using Guest mode.',
    );
  }

  Future<bool> acceptPrivacyPolicy() async {
    state = state.copyWith(isBusy: true, clearError: true, clearStatus: true);
    try {
      final ok = await _repository.recordConsent(
        policyVersion: state.policyVersion,
        idToken: state.session.idToken,
      );
      if (!mounted) return ok;
      state = state.copyWith(
        consentAccepted: ok,
        isBusy: false,
        statusMessage: ok ? 'Privacy policy accepted.' : null,
      );
      return ok;
    } on AppException catch (e) {
      if (!mounted) return false;
      state = state.copyWith(isBusy: false, errorMessage: e.userMessage);
      return false;
    }
  }

  Future<String?> exportMyData() async {
    state = state.copyWith(isBusy: true, clearError: true, clearStatus: true);
    try {
      final jsonText = await _repository.exportDataPrettyJson(
        idToken: state.session.idToken,
      );
      if (!mounted) return jsonText;
      state = state.copyWith(isBusy: false);
      return jsonText;
    } on AppException catch (e) {
      if (!mounted) return null;
      state = state.copyWith(isBusy: false, errorMessage: e.userMessage);
      return null;
    }
  }

  Future<bool> deleteMyAccountAndData() async {
    state = state.copyWith(isBusy: true, clearError: true, clearStatus: true);
    try {
      await _repository.deleteAccountAndData(idToken: state.session.idToken);
      await _authService.deleteAuthAccount();
      _ref.read(destinationProvider.notifier).clearDestination();
      await _ref.read(journeyProvider.notifier).clearJourney();
      await _ref.read(preferencesProvider.notifier).clearLocalData();
      if (!mounted) return true;
      state = const AccountState(
        statusMessage: 'Your account and data have been permanently deleted.',
      );
      return true;
    } on AppException catch (e) {
      if (!mounted) return false;
      state = state.copyWith(isBusy: false, errorMessage: e.userMessage);
      return false;
    }
  }
}

final accountProvider = StateNotifierProvider<AccountNotifier, AccountState>((
  ref,
) {
  return AccountNotifier(
    ref,
    ref.watch(authServiceProvider),
    ref.watch(accountRepositoryProvider),
  );
});

