import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:routewise/core/errors/app_exception.dart';
import 'package:routewise/core/network/api_client.dart';
import 'package:routewise/data/models/user_preferences.dart';

class AccountRepository {
  AccountRepository(this._dio);

  final Dio _dio;

  Options? _authOptions(String? idToken) {
    if (idToken == null || idToken.isEmpty) return null;
    return Options(
      headers: <String, String>{'Authorization': 'Bearer $idToken'},
    );
  }

  Future<Map<String, dynamic>> fetchProfile({String? idToken}) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/api/v1/account/me',
        options: _authOptions(idToken),
      );
      return res.data ?? const {};
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }

  Future<bool> recordConsent({
    required String policyVersion,
    String? idToken,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/consent',
        data: <String, dynamic>{'policy_version': policyVersion},
        options: _authOptions(idToken),
      );
      return (res.data?['accepted'] as bool?) ?? false;
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }

  Future<String> exportDataPrettyJson({String? idToken}) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/api/v1/account/export',
        options: _authOptions(idToken),
      );
      const encoder = JsonEncoder.withIndent('  ');
      return encoder.convert(res.data ?? const {});
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }

  Future<bool> deleteAccountAndData({String? idToken}) async {
    try {
      final res = await _dio.delete<Map<String, dynamic>>(
        '/api/v1/account/me',
        data: <String, dynamic>{'confirmed': true},
        options: _authOptions(idToken),
      );
      return (res.data?['deleted'] as bool?) ?? false;
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }

  Future<bool> migrateGuestToAccount({
    required String guestClientId,
    UserPreferences? localPreferences,
    String? idToken,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/api/v1/account/migrate-guest',
        data: <String, dynamic>{
          'guest_client_id': guestClientId,
          if (localPreferences != null)
            'local_preferences': localPreferences.toJson(),
        },
        options: _authOptions(idToken),
      );
      return (res.data?['migrated'] as bool?) ?? false;
    } on DioException catch (e) {
      throw mapDioException(e);
    }
  }
}

final accountRepositoryProvider = Provider<AccountRepository>((ref) {
  return AccountRepository(ref.watch(apiDioProvider));
});
