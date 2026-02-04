import 'dart:async';
import 'dart:convert';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:immich_mobile/models/headfwd/headfwd_enroll_payload.model.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/services/headfwd_tailscale.service.dart';
import 'package:immich_mobile/utils/url_helper.dart';

final headfwdEnrollServiceProvider = Provider(
  (ref) => HeadfwdEnrollService(
    ref.read(authProvider.notifier),
    ref.read(headfwdTailscaleServiceProvider),
  ),
);

enum HeadfwdEnrollStage {
  startingTailscale,
  waitingForTailscale,
  settingUpServer,
  claiming,
  savingSession,
}

class HeadfwdEnrollResult {
  final String accessToken;
  final String serverEndpoint;

  const HeadfwdEnrollResult({required this.accessToken, required this.serverEndpoint});
}

class HeadfwdEnrollException implements Exception {
  final String message;

  const HeadfwdEnrollException(this.message);

  @override
  String toString() => message;
}

class HeadfwdEnrollService {
  HeadfwdEnrollService(this._authNotifier, this._tailscaleService);

  final AuthNotifier _authNotifier;
  final HeadfwdTailscaleService _tailscaleService;

  static const _tailscaleTimeout = Duration(seconds: 25);
  static const _tailscalePollInterval = Duration(seconds: 1);
  static const _claimTimeout = Duration(seconds: 10);

  Future<HeadfwdEnrollResult> enroll(
    HeadfwdEnrollPayload payload, {
    void Function(HeadfwdEnrollStage stage)? onStage,
  }) async {
    onStage?.call(HeadfwdEnrollStage.startingTailscale);

    final deviceName = await _getDeviceName();
    try {
      await _tailscaleService.start(
        loginServer: payload.headscaleLoginServer,
        preauthKey: payload.headscalePreauthKey,
        deviceName: deviceName,
      );
    } on PlatformException catch (error) {
      throw HeadfwdEnrollException(error.message ?? 'Failed to start Tailscale.');
    }

    onStage?.call(HeadfwdEnrollStage.waitingForTailscale);
    await _waitForTailscaleReady();

    onStage?.call(HeadfwdEnrollStage.settingUpServer);
    final serverEndpoint = await _authNotifier.validateServerUrl(
      punycodeEncodeUrl(sanitizeUrl(payload.immichBaseUrl)),
    );

    onStage?.call(HeadfwdEnrollStage.claiming);
    final accessToken = await _claimSession(serverEndpoint, payload.enrollToken);

    return HeadfwdEnrollResult(accessToken: accessToken, serverEndpoint: serverEndpoint);
  }

  Future<void> _waitForTailscaleReady() async {
    final deadline = DateTime.now().add(_tailscaleTimeout);
    HeadfwdTailscaleStatus? lastStatus;

    while (DateTime.now().isBefore(deadline)) {
      try {
        lastStatus = await _tailscaleService.status();
      } on PlatformException catch (error) {
        throw HeadfwdEnrollException(error.message ?? 'Failed to read Tailscale status.');
      }
      if (lastStatus.state == 'error') {
        throw HeadfwdEnrollException(lastStatus.message ?? 'Tailscale reported an error.');
      }
      if (lastStatus.isReady) {
        return;
      }
      await Future.delayed(_tailscalePollInterval);
    }

    final message = lastStatus?.message ?? 'Tailscale did not become ready in time.';
    throw HeadfwdEnrollException(message);
  }

  Future<String> _claimSession(String serverEndpoint, String enrollToken) async {
    final client = http.Client();
    try {
      final uri = _buildClaimUri(serverEndpoint);
      final response = await client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'enrollToken': enrollToken}),
          )
          .timeout(_claimTimeout);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HeadfwdEnrollException('Enrollment claim failed (${response.statusCode}).');
      }

      final data = jsonDecode(response.body);
      if (data is! Map<String, dynamic>) {
        throw const HeadfwdEnrollException('Invalid claim response.');
      }

      final token = data['accessToken'] ?? data['access_token'] ?? data['token'];
      if (token is! String || token.isEmpty) {
        throw const HeadfwdEnrollException('Claim response missing access token.');
      }

      return token;
    } on TimeoutException {
      throw const HeadfwdEnrollException('Enrollment claim timed out.');
    } finally {
      client.close();
    }
  }

  Uri _buildClaimUri(String serverEndpoint) {
    final base = Uri.parse(serverEndpoint);
    var path = base.path;
    if (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (path.endsWith('/api')) {
      path = '$path/headfwd/claim';
    } else {
      path = '$path/api/headfwd/claim';
    }
    return base.replace(path: path);
  }

  Future<String> _getDeviceName() async {
    final deviceInfo = DeviceInfoPlugin();
    try {
      final iosInfo = await deviceInfo.iosInfo;
      if (iosInfo.name.isNotEmpty) {
        return iosInfo.name;
      }
      return iosInfo.model;
    } catch (_) {
      return 'immich-ios';
    }
  }
}
