import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/app_role.dart';
import '../models/registration_request.dart';
import '../models/user_profile.dart';

class UserProfileRepository {
  UserProfileRepository(this._firestore);

  final FirebaseFirestore _firestore;

  /// Emulator / slow GMS often stalls Firestore; keep UI responsive.
  static const Duration firestoreTimeout = Duration(seconds: 6);

  CollectionReference<Map<String, dynamic>> get _users =>
      _firestore.collection('users');

  CollectionReference<Map<String, dynamic>> get _requests =>
      _firestore.collection('registration_requests');

  /// Only server-confirmed snapshots may authorize a session.
  Stream<UserProfile?> watchProfile(String userId) {
    return _users.doc(userId).snapshots(includeMetadataChanges: true).map((
      snapshot,
    ) {
      if (snapshot.metadata.isFromCache || snapshot.metadata.hasPendingWrites) {
        return null;
      }
      final data = snapshot.data();
      return data == null ? null : UserProfile.fromFirestore(snapshot.id, data);
    });
  }

  Future<void> submitRegistrationRequest({
    required String userId,
    required String email,
    required String displayName,
  }) async {
    final userRef = _users.doc(userId);
    final requestRef = _requests.doc(userId);
    final name = displayName.trim();
    await _firestore
        .runTransaction((transaction) async {
          final profile = await transaction.get(userRef);
          final registration = await transaction.get(requestRef);
          if (profile.exists && registration.exists) return;
          if (profile.exists) {
            final data = profile.data()!;
            if (data['status'] != AccountStatus.pending.id ||
                data['role'] != AppRole.specialist.id ||
                data['email'] != email) {
              return;
            }
          }
          if (registration.exists && !profile.exists) {
            throw StateError('Registration requires administrator review');
          }
          final identity = <String, Object?>{
            'email': email,
            'displayName': name.isEmpty ? email : name,
            'status': AccountStatus.pending.id,
            'createdAt': FieldValue.serverTimestamp(),
            'reviewedAt': null,
            'reviewedBy': null,
          };
          if (!profile.exists) {
            transaction.set(userRef, {
              ...identity,
              'role': AppRole.specialist.id,
            });
          }
          if (!registration.exists) {
            transaction.set(requestRef, {
              ...identity,
              'requestedRole': AppRole.specialist.id,
              'reviewNote': null,
            });
          }
        })
        .timeout(firestoreTimeout);
  }

  Stream<List<RegistrationRequest>> watchPendingRequests() {
    return _requests
        .where('status', isEqualTo: AccountStatus.pending.id)
        .snapshots(includeMetadataChanges: true)
        .map((snapshot) {
          if (snapshot.metadata.isFromCache ||
              snapshot.metadata.hasPendingWrites) {
            return <RegistrationRequest>[];
          }
          final items = snapshot.docs
              .map(
                (doc) => RegistrationRequest.fromFirestore(doc.id, doc.data()),
              )
              .toList();
          items.sort((a, b) {
            final left = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
            final right = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
            return right.compareTo(left);
          });
          return items;
        });
  }

  Stream<List<UserProfile>> watchAllUsers() {
    return _users.snapshots(includeMetadataChanges: true).map((snapshot) {
      if (snapshot.metadata.isFromCache || snapshot.metadata.hasPendingWrites) {
        return <UserProfile>[];
      }
      final items = snapshot.docs
          .map((doc) => UserProfile.fromFirestore(doc.id, doc.data()))
          .toList();
      items.sort((a, b) => a.email.compareTo(b.email));
      return items;
    });
  }

  Future<void> approveRegistration({
    required String userId,
    required AppRole role,
    required String reviewerId,
  }) async {
    final now = FieldValue.serverTimestamp();
    final batch = _firestore.batch();
    batch.set(_users.doc(userId), {
      'role': role.id,
      'status': AccountStatus.approved.id,
      'reviewedAt': now,
      'reviewedBy': reviewerId,
    }, SetOptions(merge: true));
    batch.set(_requests.doc(userId), {
      'status': AccountStatus.approved.id,
      'requestedRole': role.id,
      'reviewedAt': now,
      'reviewedBy': reviewerId,
    }, SetOptions(merge: true));
    await batch.commit().timeout(firestoreTimeout);
  }

  Future<void> rejectRegistration({
    required String userId,
    required String reviewerId,
    String? note,
  }) async {
    final now = FieldValue.serverTimestamp();
    final batch = _firestore.batch();
    batch.set(_users.doc(userId), {
      'status': AccountStatus.rejected.id,
      'reviewedAt': now,
      'reviewedBy': reviewerId,
    }, SetOptions(merge: true));
    batch.set(_requests.doc(userId), {
      'status': AccountStatus.rejected.id,
      'reviewedAt': now,
      'reviewedBy': reviewerId,
      'reviewNote': ?note,
    }, SetOptions(merge: true));
    await batch.commit().timeout(firestoreTimeout);
  }

  Future<void> updateUserRole({
    required String userId,
    required AppRole role,
    required String reviewerId,
  }) async {
    await _users
        .doc(userId)
        .set({
          'role': role.id,
          'status': AccountStatus.approved.id,
          'reviewedAt': FieldValue.serverTimestamp(),
          'reviewedBy': reviewerId,
        }, SetOptions(merge: true))
        .timeout(firestoreTimeout);
  }
}
