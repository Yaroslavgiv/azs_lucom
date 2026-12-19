import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/auth_user.dart';
import '../models/registration_request.dart';
import '../models/user_profile.dart';
import '../repositories/auth_repository.dart';
import '../repositories/user_profile_repository.dart';

final userProfileRepositoryProvider = Provider<UserProfileRepository>((ref) {
  return UserProfileRepository(FirebaseFirestore.instance);
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return FirebaseAuthRepository(
    FirebaseAuth.instance,
    ref.watch(userProfileRepositoryProvider),
  );
});

final authStateProvider = StreamProvider<AuthUser?>((ref) {
  return ref.watch(authRepositoryProvider).authStateChanges();
});

final currentUserProfileProvider = StreamProvider.autoDispose<UserProfile?>((
  ref,
) {
  final user = ref.watch(authStateProvider).asData?.value;
  if (user == null) return Stream<UserProfile?>.value(null);
  return ref.watch(userProfileRepositoryProvider).watchProfile(user.id);
});

/// The profile alone is not proof of privileged identity: existing profile
/// records predate the restricted rules. The backend enforces this again.
final trustedAdminProvider = FutureProvider.autoDispose<bool>((ref) async {
  final identity = ref.watch(authStateProvider).asData?.value;
  final profile = ref.watch(currentUserProfileProvider).asData?.value;
  final user = FirebaseAuth.instance.currentUser;
  if (identity == null ||
      user == null ||
      user.uid != identity.id ||
      profile == null ||
      profile.id != identity.id ||
      !profile.canManageUsers) {
    return false;
  }
  try {
    final token = await user.getIdTokenResult();
    return FirebaseAuth.instance.currentUser?.uid == identity.id &&
        token.claims?['azs_admin'] == true &&
        token.claims?['email_verified'] == true;
  } catch (_) {
    return false;
  }
});

final pendingRegistrationRequestsProvider =
    StreamProvider.autoDispose<List<RegistrationRequest>>((ref) {
      if (ref.watch(trustedAdminProvider).asData?.value != true) {
        return Stream.value(const <RegistrationRequest>[]);
      }
      return ref.watch(userProfileRepositoryProvider).watchPendingRequests();
    });

final managedUsersProvider = StreamProvider.autoDispose<List<UserProfile>>((
  ref,
) {
  if (ref.watch(trustedAdminProvider).asData?.value != true) {
    return Stream.value(const <UserProfile>[]);
  }
  return ref.watch(userProfileRepositoryProvider).watchAllUsers();
});
