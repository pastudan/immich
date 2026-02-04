import 'dart:convert';

class HeadfwdEnrollPayload {
  final int version;
  final String type;
  final String immichBaseUrl;
  final String headscaleLoginServer;
  final String headscalePreauthKey;
  final String enrollToken;
  final DateTime expiresAt;

  const HeadfwdEnrollPayload({
    required this.version,
    required this.type,
    required this.immichBaseUrl,
    required this.headscaleLoginServer,
    required this.headscalePreauthKey,
    required this.enrollToken,
    required this.expiresAt,
  });

  factory HeadfwdEnrollPayload.parse(String raw) {
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Invalid QR payload format');
    }
    return HeadfwdEnrollPayload.fromJson(data);
  }

  factory HeadfwdEnrollPayload.fromJson(Map<String, dynamic> json) {
    final immich = json['immich'];
    final headscale = json['headscale'];

    final immichMap = immich is Map ? immich : const {};
    final headscaleMap = headscale is Map ? headscale : const {};

    final version = json['v'] ?? json['version'];
    final type = json['type'];
    final immichBaseUrl = immichMap['baseUrl'] ?? immichMap['base_url'];
    final loginServer = headscaleMap['loginServer'] ?? headscaleMap['login_server'];
    final preauthKey = headscaleMap['preauthKey'] ?? headscaleMap['preauth_key'];
    final enrollToken = json['enrollToken'] ?? json['enroll_token'];
    final expiresAt = json['expiresAt'] ?? json['expires_at'];

    if (version is! int) {
      throw const FormatException('Missing or invalid version');
    }
    if (type is! String) {
      throw const FormatException('Missing or invalid type');
    }
    if (immichBaseUrl is! String) {
      throw const FormatException('Missing immich baseUrl');
    }
    if (loginServer is! String) {
      throw const FormatException('Missing headscale loginServer');
    }
    if (preauthKey is! String) {
      throw const FormatException('Missing headscale preauthKey');
    }
    if (enrollToken is! String) {
      throw const FormatException('Missing enroll token');
    }
    if (expiresAt is! String) {
      throw const FormatException('Missing expiresAt');
    }

    final expires = DateTime.tryParse(expiresAt);
    if (expires == null) {
      throw const FormatException('Invalid expiresAt value');
    }

    final payload = HeadfwdEnrollPayload(
      version: version,
      type: type,
      immichBaseUrl: immichBaseUrl,
      headscaleLoginServer: loginServer,
      headscalePreauthKey: preauthKey,
      enrollToken: enrollToken,
      expiresAt: expires,
    );

    payload.validate();
    return payload;
  }

  bool get isExpired => expiresAt.toUtc().isBefore(DateTime.now().toUtc());

  void validate() {
    if (version != 1) {
      throw FormatException('Unsupported QR version: $version');
    }
    if (type != 'headfwd/immich-enroll') {
      throw const FormatException('Unsupported QR type');
    }
    if (immichBaseUrl.trim().isEmpty) {
      throw const FormatException('Missing Immich base URL');
    }
    if (!_isValidUrl(immichBaseUrl)) {
      throw const FormatException('Invalid Immich base URL');
    }
    if (headscaleLoginServer.trim().isEmpty) {
      throw const FormatException('Missing headscale login server');
    }
    if (!_isValidUrl(headscaleLoginServer)) {
      throw const FormatException('Invalid headscale login server');
    }
    if (headscalePreauthKey.trim().isEmpty) {
      throw const FormatException('Missing headscale preauth key');
    }
    if (enrollToken.trim().isEmpty) {
      throw const FormatException('Missing enroll token');
    }
    if (isExpired) {
      throw const FormatException('QR code has expired');
    }
  }

  bool _isValidUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null && uri.isAbsolute && uri.scheme.startsWith('http');
  }
}
