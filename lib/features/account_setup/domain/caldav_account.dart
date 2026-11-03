class CalDavAccount {
  const CalDavAccount({
    required this.accountId,
    required this.displayName,
    required this.serverUrl,
    required this.createdAt,
    required this.updatedAt,
    this.principalUrl,
    this.homeSetUrl,
    this.isEnabled = true,
  });

  final String accountId;
  final String displayName;
  final Uri serverUrl;
  final Uri? principalUrl;
  final Uri? homeSetUrl;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isEnabled;
}
