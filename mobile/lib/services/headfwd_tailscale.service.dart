import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

final headfwdTailscaleServiceProvider = Provider((ref) => HeadfwdTailscaleService());

class HeadfwdTailscaleStatus {
  final String state;
  final String? message;

  const HeadfwdTailscaleStatus({required this.state, this.message});

  factory HeadfwdTailscaleStatus.fromMap(Map<dynamic, dynamic> data) {
    final state = data['state']?.toString() ?? 'unknown';
    final message = data['message']?.toString();
    return HeadfwdTailscaleStatus(state: state, message: message);
  }

  bool get isReady => state == 'connected' || state == 'running';
}

class HeadfwdTailscaleService {
  static const MethodChannel _channel = MethodChannel('headfwd/tailscale');

  Future<void> start({required String loginServer, required String preauthKey, required String deviceName}) async {
    await _channel.invokeMethod('start', {
      'loginServer': loginServer,
      'preauthKey': preauthKey,
      'deviceName': deviceName,
    });
  }

  Future<HeadfwdTailscaleStatus> status() async {
    final result = await _channel.invokeMethod('status');
    if (result is Map) {
      return HeadfwdTailscaleStatus.fromMap(result);
    }
    if (result is String) {
      return HeadfwdTailscaleStatus(state: result);
    }
    return const HeadfwdTailscaleStatus(state: 'unknown');
  }

  Future<void> stop() async {
    await _channel.invokeMethod('stop');
  }
}
