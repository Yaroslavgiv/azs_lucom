import 'session.dart';

IdentitySession createWebIdentity(String issuer) =>
    throw UnsupportedError('Browser identity is available only on web');
