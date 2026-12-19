import 'package:azs_app/core/models/app_role.dart';
import 'package:azs_app/core/models/registration_request.dart';
import 'package:azs_app/core/models/user_profile.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only an approved admin can manage users', () {
    for (final role in AppRole.values) {
      for (final status in AccountStatus.values) {
        final profile = UserProfile(
          id: 'synthetic-user',
          email: 'user@example.test',
          displayName: 'Test',
          role: role,
          status: status,
        );
        expect(profile.canAccessApp, status == AccountStatus.approved);
        expect(
          profile.canManageUsers,
          role == AppRole.admin && status == AccountStatus.approved,
        );
      }
    }
  });

  test('unknown role and status fail closed', () {
    final profile = UserProfile.fromFirestore('synthetic-user', {
      'role': 'unknown',
      'status': 'unknown',
    });

    expect(profile.role, AppRole.specialist);
    expect(profile.canAccessApp, isFalse);
    expect(profile.canManageUsers, isFalse);
  });

  test('server timestamps and legacy ISO dates remain readable', () {
    final date = DateTime.utc(2026, 12, 18);
    final data = {
      'createdAt': Timestamp.fromDate(date),
      'reviewedAt': date.toIso8601String(),
    };
    final profile = UserProfile.fromFirestore('synthetic-user', data);
    final registration = RegistrationRequest.fromFirestore(
      'synthetic-user',
      data,
    );

    expect(profile.createdAt?.toUtc(), date);
    expect(profile.reviewedAt?.toUtc(), date);
    expect(registration.createdAt?.toUtc(), date);
    expect(registration.reviewedAt?.toUtc(), date);
  });
}
