class MdblistOAuthTokens {
  const MdblistOAuthTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresInSeconds,
    required this.issuedAt,
  });

  final String accessToken;
  final String? refreshToken;
  final int expiresInSeconds;
  final DateTime issuedAt;

  DateTime get expiresAt => issuedAt.add(Duration(seconds: expiresInSeconds));

  Map<String, Object?> toJson() => {
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'expiresInSeconds': expiresInSeconds,
    'issuedAt': issuedAt.toUtc().millisecondsSinceEpoch,
  };

  factory MdblistOAuthTokens.fromJson(Object? value) {
    if (value is! Map ||
        value['accessToken'] is! String ||
        (value['refreshToken'] != null && value['refreshToken'] is! String) ||
        value['expiresInSeconds'] is! int ||
        value['issuedAt'] is! int) {
      throw const FormatException('MDBList 授权凭据格式无效');
    }
    final accessToken = (value['accessToken'] as String).trim();
    final refreshToken = (value['refreshToken'] as String?)?.trim();
    final expiresInSeconds = value['expiresInSeconds'] as int;
    final issuedAt = value['issuedAt'] as int;
    if (accessToken.isEmpty ||
        (refreshToken != null && refreshToken.isEmpty) ||
        expiresInSeconds < 0 ||
        expiresInSeconds > 31536000 ||
        issuedAt <= 0) {
      throw const FormatException('MDBList 授权凭据格式无效');
    }
    return MdblistOAuthTokens(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresInSeconds: expiresInSeconds,
      issuedAt: DateTime.fromMillisecondsSinceEpoch(issuedAt, isUtc: true),
    );
  }
}
