class PairingLinkException implements Exception {
  const PairingLinkException(this.message);

  final String message;

  @override
  String toString() => 'PairingLinkException: $message';
}

final RegExp _fingerprintPattern = RegExp(r'^[0-9a-f]{64}$');
final RegExp _codePattern = RegExp(r'^[A-Z2-7]{32}$');

class PairingLink {
  const PairingLink({
    required this.hosts,
    required this.port,
    required this.fingerprint,
    required this.code,
    required this.macName,
  });

  final List<String> hosts;
  final int port;
  final String fingerprint;
  final String code;
  final String macName;

  static PairingLink parse(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const PairingLinkException('Enter a pairing link.');
    }

    final Uri uri;
    try {
      uri = Uri.parse(trimmed);
    } on FormatException {
      throw const PairingLinkException('Invalid pairing link.');
    }

    if (uri.scheme != 'dori-dock' || uri.host != 'pair') {
      throw const PairingLinkException('Expected a dori-dock://pair link.');
    }

    final params = uri.queryParameters;
    final version = params['v'];
    if (version != '1') {
      throw const PairingLinkException('Unsupported pairing link version.');
    }

    final rawHosts = params['h'];
    if (rawHosts == null || rawHosts.trim().isEmpty) {
      throw const PairingLinkException('The pairing link has no host.');
    }
    final hosts = <String>[];
    for (final entry in rawHosts.split(',')) {
      final host = entry.trim();
      if (host.isEmpty || host.contains('/') || host.contains(' ')) {
        throw const PairingLinkException('Invalid host in the pairing link.');
      }
      if (!hosts.contains(host)) {
        hosts.add(host);
      }
    }
    if (hosts.isEmpty) {
      throw const PairingLinkException('The pairing link has no host.');
    }

    final portStr = params['p'];
    final port = portStr == null || portStr.isEmpty ? 7414 : int.tryParse(portStr);
    if (port == null || port < 1 || port > 65535) {
      throw const PairingLinkException('Invalid port in the pairing link.');
    }

    final fingerprint = params['fp']?.trim().toLowerCase();
    if (fingerprint == null || !_fingerprintPattern.hasMatch(fingerprint)) {
      throw const PairingLinkException('Invalid certificate fingerprint in the pairing link.');
    }

    final code = params['c']?.trim().toUpperCase();
    if (code == null || !_codePattern.hasMatch(code)) {
      throw const PairingLinkException('Invalid pairing code in the link.');
    }

    final macName = params['n']?.trim();
    final resolvedMacName = (macName == null || macName.isEmpty) ? 'Mac' : macName;

    return PairingLink(
      hosts: List<String>.unmodifiable(hosts),
      port: port,
      fingerprint: fingerprint,
      code: code,
      macName: resolvedMacName,
    );
  }
}
