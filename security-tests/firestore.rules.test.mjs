import { after, before, beforeEach, test } from 'node:test';
import { readFileSync } from 'node:fs';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { collection, deleteDoc, doc, getDoc, getDocs, serverTimestamp, setDoc, updateDoc, writeBatch } from 'firebase/firestore';

const projectId = 'demo-azs-security';
let env;

before(async () => {
  if (!process.env.FIRESTORE_EMULATOR_HOST) {
    throw new Error('Tests require the local Firestore emulator');
  }
  env = await initializeTestEnvironment({
    projectId,
    firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
});
after(async () => { if (env) await env.cleanup(); });

const user = (uid, role = 'specialist', status = 'approved') => ({
  email: uid + '@example.test', displayName: uid, role, status,
  createdAt: '2026-01-01T00:00:00Z', reviewedAt: null, reviewedBy: null,
});
const registration = uid => ({
  email: uid + '@example.test', displayName: uid, requestedRole: 'specialist',
  status: 'pending', createdAt: '2026-01-01T00:00:00Z',
  reviewedAt: null, reviewedBy: null, reviewNote: null,
});
const db = (uid, claims = {}) => env.authenticatedContext(uid, {
  email: uid + '@example.test', email_verified: true, ...claims,
}).firestore();
const admin = () => db('admin', { azs_admin: true });
const profile = (store, uid) => doc(store, 'users', uid);
const request = (store, uid) => doc(store, 'registration_requests', uid);

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async context => {
    const store = context.firestore();
    await Promise.all([
      setDoc(profile(store, 'admin'), user('admin', 'admin')),
      setDoc(profile(store, 'manager'), user('manager', 'manager')),
      setDoc(profile(store, 'worker'), user('worker')),
      setDoc(profile(store, 'legacy-admin'), user('legacy-admin', 'admin')),
      setDoc(profile(store, 'pending'), user('pending', 'specialist', 'pending')),
      setDoc(request(store, 'pending'), registration('pending')),
      setDoc(profile(store, 'rejected-admin'), user('rejected-admin', 'admin', 'rejected')),
      setDoc(doc(store, 'stations', 'synthetic-station'), { name: 'Test station' }),
      setDoc(doc(store, 'requests', 'synthetic-request'), { status: 'open' }),
    ]);
  });
});

async function register(store, uid, overrides = {}) {
  const identity = {
    email: uid + '@example.test', displayName: uid, status: 'pending',
    createdAt: serverTimestamp(), reviewedAt: null, reviewedBy: null,
  };
  const batch = writeBatch(store);
  batch.set(profile(store, uid), { ...identity, role: 'specialist', ...overrides });
  batch.set(request(store, uid), {
    ...identity, requestedRole: 'specialist', reviewNote: null,
  });
  return batch.commit();
}

async function review(store, reviewer, status, role = 'specialist') {
  const batch = writeBatch(store);
  const fields = { status, reviewedBy: reviewer, reviewedAt: serverTimestamp() };
  batch.update(profile(store, 'pending'), { ...fields, role });
  batch.update(request(store, 'pending'), { ...fields, requestedRole: role });
  return batch.commit();
}

test('anonymous access is denied', async () => {
  const store = env.unauthenticatedContext().firestore();
  await assertFails(getDoc(profile(store, 'worker')));
  await assertFails(getDocs(collection(store, 'users')));
  await assertFails(getDoc(doc(store, 'stations', 'synthetic-station')));
});

test('registration creates only a paired pending specialist profile', async () => {
  const store = db('new');
  await assertSucceeds(register(store, 'new'));
  await assertSucceeds(getDoc(profile(store, 'new')));
  await assertSucceeds(getDoc(request(store, 'new')));
  await assertFails(register(db('fake'), 'fake', { role: 'admin' }));
  await assertFails(register(db('fake'), 'fake', { status: 'approved' }));
  await assertFails(register(db('fake'), 'fake', { email: 'other@example.test' }));
  await assertFails(register(db('fake'), 'other'));
  await assertFails(register(db('fake'), 'fake', { scope: '*' }));
  await assertFails(setDoc(profile(db('solo'), 'solo'), {
    ...user('solo', 'specialist', 'pending'), createdAt: serverTimestamp(),
  }));
});

test('ordinary accounts cannot enumerate, change roles or delete profiles', async () => {
  for (const uid of ['worker', 'manager', 'pending', 'legacy-admin']) {
    const store = db(uid);
    await assertSucceeds(getDoc(profile(store, uid)));
    await assertFails(getDoc(profile(store, 'admin')));
    await assertFails(getDocs(collection(store, 'users')));
    await assertFails(getDocs(collection(store, 'registration_requests')));
    await assertFails(updateDoc(profile(store, uid), { role: 'admin', status: 'approved' }));
    await assertFails(deleteDoc(profile(store, uid)));
  }
});

test('trusted admin needs verified identity, claim and approved admin profile', async () => {
  await assertSucceeds(getDocs(collection(admin(), 'users')));
  await assertSucceeds(getDocs(collection(admin(), 'registration_requests')));
  await assertFails(getDocs(collection(db('admin', { azs_admin: true, email_verified: false }), 'users')));
  await assertFails(getDocs(collection(db('worker', { azs_admin: true }), 'users')));
  await assertFails(getDocs(collection(db('rejected-admin', { azs_admin: true }), 'users')));
  await assertFails(getDocs(collection(db('unknown', { azs_admin: true }), 'users')));
});

test('admin can approve paired request; client cannot spoof reviewer or timestamp', async () => {
  await assertFails(review(db('manager'), 'manager', 'approved'));
  await assertFails(review(admin(), 'manager', 'approved'));
  await assertFails(updateDoc(profile(admin(), 'pending'), {
    role: 'admin', status: 'approved', reviewedBy: 'admin', reviewedAt: serverTimestamp(),
  }));
  await assertSucceeds(review(admin(), 'admin', 'approved', 'manager'));
  await assertFails(review(admin(), 'admin', 'rejected'));
  await assertFails(updateDoc(profile(admin(), 'admin'), {
    role: 'specialist', reviewedBy: 'admin', reviewedAt: serverTimestamp(),
  }));
  await assertFails(updateDoc(profile(admin(), 'worker'), {
    role: 'manager', reviewedBy: 'admin', reviewedAt: 'fake',
  }));
  await assertSucceeds(updateDoc(profile(admin(), 'worker'), {
    role: 'manager', reviewedBy: 'admin', reviewedAt: serverTimestamp(),
  }));
  await assertFails(updateDoc(profile(admin(), 'worker'), {
    role: 'admin', reviewedBy: 'admin', reviewedAt: serverTimestamp(), scope: '*',
  }));
});

test('admin can reject only a pending paired registration', async () => {
  await assertSucceeds(review(admin(), 'admin', 'rejected'));
  await assertFails(review(admin(), 'admin', 'approved'));
  await assertFails(updateDoc(request(db('pending'), 'pending'), { status: 'approved' }));
});

test('operational and unknown collections are blocked for every client', async () => {
  for (const store of [db('pending'), db('worker'), db('manager'), admin()]) {
    for (const [name, id] of [
      ['stations', 'synthetic-station'], ['requests', 'synthetic-request'],
      ['maintenance', 'test'], ['station_equipment', 'test'],
      ['unknown', 'test'],
    ]) {
      const ref = doc(store, name, id);
      await assertFails(getDoc(ref));
      await assertFails(getDocs(collection(store, name)));
      await assertFails(setDoc(ref, { status: 'done' }));
      await assertFails(deleteDoc(ref));
    }
  }
});
