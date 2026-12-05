import { Injectable, inject } from '@angular/core';
import {
  AuthError,
  EmailAuthProvider,
  MultiFactorError,
  MultiFactorResolver,
  TotpMultiFactorGenerator,
  TotpSecret,
  User,
  getIdTokenResult,
  getMultiFactorResolver,
  multiFactor,
  onAuthStateChanged,
  reauthenticateWithCredential,
  signInWithEmailAndPassword,
  signOut,
} from 'firebase/auth';
import { doc, getDoc } from 'firebase/firestore';
import { BehaviorSubject, Observable, filter, firstValueFrom, map, take } from 'rxjs';

import { FIREBASE_AUTH, FIRESTORE } from '../firebase/firebase-client';
import { environment } from '../../../environments/environment';

export type AdminAuthStatus =
  | 'loading'
  | 'authenticated'
  | 'unauthenticated'
  | 'unauthorized'
  | 'verification-unavailable'
  | 'mfa-challenge-required'
  | 'mfa-enrollment-required'
  | 'mfa-sign-in-required';

export interface AdminUser {
  uid: string;
  email: string;
  displayName: string;
  role: 'admin';
}

export interface AdminAuthState {
  status: AdminAuthStatus;
  user: AdminUser | null;
  message: string | null;
}

export interface AdminIdentity {
  uid: string;
  email: string | null;
  displayName: string | null;
}

export interface AdminProfileSnapshot {
  exists: boolean;
  data: Record<string, unknown> | undefined;
}

export interface AdminIdentityResolution {
  state: AdminAuthState;
  shouldSignOut: boolean;
}

export interface AdminMfaEvidence {
  hasTotpEnrollment: boolean;
  signInSecondFactor: string | null;
}

export class AdminAuthError extends Error {
  constructor(
    readonly kind:
      | 'invalid-credentials'
      | 'unauthorized'
      | 'unavailable'
      | 'mfa-challenge-required'
      | 'mfa-enrollment-required'
      | 'invalid-mfa-code',
    message: string,
  ) {
    super(message);
    this.name = 'AdminAuthError';
  }
}

const INITIAL_STATE: AdminAuthState = {
  status: 'loading',
  user: null,
  message: null,
};

@Injectable({ providedIn: 'root' })
export class AuthService {
  private readonly firebaseAuth = inject(FIREBASE_AUTH);
  private readonly firestore = inject(FIRESTORE);
  private readonly stateSubject = new BehaviorSubject<AdminAuthState>(INITIAL_STATE);
  private authGeneration = 0;
  private flowGeneration = 0;
  private resolver: MultiFactorResolver | null = null;
  private enrollmentSecret: TotpSecret | null = null;
  private enrollmentUid: string | null = null;

  readonly state$ = this.stateSubject.asObservable();
  readonly currentUser$ = this.state$.pipe(map((state) => state.user));

  constructor() {
    onAuthStateChanged(this.firebaseAuth, (user) => {
      const generation = ++this.authGeneration;
      if (user) this.resolver = null;
      if (!user && this.stateSubject.value.status !== 'mfa-challenge-required') {
        this.clearMfaTransient();
      }
      if (user && this.enrollmentUid && user.uid !== this.enrollmentUid) {
        this.clearMfaTransient();
      }
      void this.resolveFirebaseUser(user, generation);
    });
  }

  currentState(): AdminAuthState {
    return this.stateSubject.value;
  }

  sessionState(): Observable<AdminAuthState> {
    return this.state$.pipe(
      filter((state) => state.status !== 'loading'),
      take(1),
    );
  }

  async login(email: string, password: string): Promise<AdminUser> {
    const flow = ++this.flowGeneration;
    this.clearMfaTransient();
    this.stateSubject.next(INITIAL_STATE);

    try {
      await signInWithEmailAndPassword(this.firebaseAuth, email.trim(), password);
      if (flow !== this.flowGeneration) throw new AdminAuthError('unavailable', 'Connexion interrompue.');
      const state = await firstValueFrom(this.sessionState());

      if (state.status === 'authenticated' && state.user) {
        return state.user;
      }

      if (state.status === 'verification-unavailable') {
        throw new AdminAuthError(
          'unavailable',
          state.message ?? 'Impossible de vérifier les droits administrateur pour le moment.',
        );
      }

      if (state.status === 'mfa-enrollment-required') {
        throw new AdminAuthError('mfa-enrollment-required', 'Activez la double authentification pour continuer.');
      }

      if (state.status === 'mfa-sign-in-required') {
        throw new AdminAuthError('unavailable', 'Reconnectez-vous avec votre second facteur.');
      }

      throw new AdminAuthError(
        'unauthorized',
        state.message ?? 'Ce compte ne dispose pas des droits administrateur.',
      );
    } catch (error) {
      if (error instanceof AdminAuthError) {
        throw error;
      }

      if ((error as Partial<AuthError>)?.code === 'auth/multi-factor-auth-required') {
        if (flow !== this.flowGeneration) throw new AdminAuthError('unavailable', 'Connexion interrompue.');
        const resolver = getMultiFactorResolver(this.firebaseAuth, error as MultiFactorError);
        if (!resolver.hints.some((hint) => hint.factorId === TotpMultiFactorGenerator.FACTOR_ID)) {
          throw new AdminAuthError('unavailable', 'Aucun facteur TOTP compatible pour ce compte.');
        }
        this.resolver = resolver;
        this.stateSubject.next({ status: 'mfa-challenge-required', user: null, message: null });
        throw new AdminAuthError('mfa-challenge-required', 'Saisissez le code de votre application d’authentification.');
      }

      this.stateSubject.next({ status: 'unauthenticated', user: null, message: null });
      throw mapFirebaseAuthError(error);
    }
  }

  challengeFactors(): ReadonlyArray<{ index: number; label: string }> {
    return this.resolver?.hints
      .map((hint, index) => ({ hint, index }))
      .filter(({ hint }) => hint.factorId === TotpMultiFactorGenerator.FACTOR_ID)
      .map(({ hint, index }) => ({ index, label: hint.displayName || `Authentificateur ${index + 1}` })) ?? [];
  }

  async completeMfaChallenge(index: number, code: string): Promise<AdminUser> {
    const resolver = this.resolver;
    const hint = resolver?.hints[index];
    if (!resolver || hint?.factorId !== TotpMultiFactorGenerator.FACTOR_ID) {
      throw new AdminAuthError('unavailable', 'Recommencez la connexion.');
    }
    if (!/^\d{6}$/.test(code)) throw new AdminAuthError('invalid-mfa-code', 'Saisissez un code à 6 chiffres.');

    const flow = this.flowGeneration;
    this.stateSubject.next(INITIAL_STATE);
    try {
      await resolver.resolveSignIn(TotpMultiFactorGenerator.assertionForSignIn(hint.uid, code));
      if (flow !== this.flowGeneration) throw new AdminAuthError('unavailable', 'Connexion interrompue.');
      this.resolver = null;
      const state = await firstValueFrom(this.sessionState());
      if (state.status === 'authenticated' && state.user) return state.user;
      throw new AdminAuthError('unauthorized', 'Ce compte ne dispose pas des droits administrateur.');
    } catch (error) {
      if (error instanceof AdminAuthError) throw error;
      if (flow === this.flowGeneration) {
        this.stateSubject.next({ status: 'mfa-challenge-required', user: null, message: null });
      }
      throw mapMfaError(error);
    }
  }

  cancelMfaChallenge(): void {
    ++this.flowGeneration;
    this.clearMfaTransient();
    this.stateSubject.next({ status: 'unauthenticated', user: null, message: null });
  }

  async beginTotpEnrollment(password: string): Promise<string> {
    const user = this.enrollmentUser();
    if (!user.emailVerified) {
      throw new AdminAuthError('unavailable', 'Vérifiez votre adresse e-mail avant d’activer la double authentification.');
    }
    const flow = this.flowGeneration;
    this.enrollmentSecret = null;
    try {
      await reauthenticateWithCredential(
        user,
        EmailAuthProvider.credential(user.email ?? '', password),
      );
      const session = await multiFactor(user).getSession();
      const secret = await TotpMultiFactorGenerator.generateSecret(session);
      if (flow !== this.flowGeneration || this.firebaseAuth.currentUser?.uid !== user.uid) {
        throw new AdminAuthError('unavailable', 'Session modifiée. Recommencez.');
      }
      this.enrollmentSecret = secret;
      return secret.secretKey;
    } catch (error) {
      if (error instanceof AdminAuthError) throw error;
      throw mapFirebaseAuthError(error);
    }
  }

  async completeTotpEnrollment(code: string): Promise<void> {
    const user = this.enrollmentUser();
    const secret = this.enrollmentSecret;
    if (!secret) throw new AdminAuthError('unavailable', 'Recommencez la configuration.');
    if (!/^\d{6}$/.test(code)) throw new AdminAuthError('invalid-mfa-code', 'Saisissez un code à 6 chiffres.');
    const flow = this.flowGeneration;
    try {
      await multiFactor(user).enroll(TotpMultiFactorGenerator.assertionForEnrollment(secret, code), 'Axiora Admin');
      if (flow !== this.flowGeneration) throw new AdminAuthError('unavailable', 'Session modifiée. Recommencez.');
      this.clearMfaTransient();
      await this.logout();
    } catch (error) {
      if (error instanceof AdminAuthError) throw error;
      throw mapMfaError(error);
    }
  }

  cancelTotpEnrollment(): void {
    ++this.flowGeneration;
    this.enrollmentSecret = null;
  }

  async logout(): Promise<void> {
    ++this.flowGeneration;
    ++this.authGeneration;
    this.clearMfaTransient();
    await signOut(this.firebaseAuth);
    this.stateSubject.next({ status: 'unauthenticated', user: null, message: null });
  }

  private async resolveFirebaseUser(user: User | null, generation: number): Promise<void> {
    if (!user) {
      if (
        this.stateSubject.value.status !== 'unauthorized' &&
        this.stateSubject.value.status !== 'mfa-challenge-required'
      ) {
        this.stateSubject.next({ status: 'unauthenticated', user: null, message: null });
      }
      return;
    }

    this.stateSubject.next(INITIAL_STATE);

    const resolution = await resolveAdminIdentity(user, async (uid) => {
      const snapshot = await getDoc(doc(this.firestore, 'users', uid));
      return { exists: snapshot.exists(), data: snapshot.data() };
    }, environment.requireAdminTotp ? async () => {
      const token = await getIdTokenResult(user, true);
      const firebaseClaims = token.claims['firebase'] as { sign_in_second_factor?: unknown } | undefined;
      return {
        hasTotpEnrollment: multiFactor(user).enrolledFactors.some(
          (factor) => factor.factorId === TotpMultiFactorGenerator.FACTOR_ID,
        ),
        signInSecondFactor:
          typeof firebaseClaims?.sign_in_second_factor === 'string'
            ? firebaseClaims.sign_in_second_factor
            : null,
      };
    } : undefined);
    if (generation !== this.authGeneration) {
      return;
    }

    this.stateSubject.next(resolution.state);
    this.enrollmentUid = resolution.state.status === 'mfa-enrollment-required' ? user.uid : null;
    if (resolution.state.status === 'mfa-sign-in-required') this.clearMfaTransient();
    if (resolution.shouldSignOut) {
      await signOut(this.firebaseAuth);
    }
  }

  private enrollmentUser(): User {
    const user = this.firebaseAuth.currentUser;
    if (
      !user ||
      this.stateSubject.value.status !== 'mfa-enrollment-required' ||
      this.enrollmentUid !== user.uid
    ) {
      throw new AdminAuthError('unauthorized', 'Recommencez la connexion administrateur.');
    }
    return user;
  }

  private clearMfaTransient(): void {
    this.resolver = null;
    this.enrollmentSecret = null;
    this.enrollmentUid = null;
  }
}

export async function resolveAdminIdentity(
  identity: AdminIdentity,
  loadProfile: (uid: string) => Promise<AdminProfileSnapshot>,
  loadMfa?: () => Promise<AdminMfaEvidence>,
): Promise<AdminIdentityResolution> {
  let profileSnapshot: AdminProfileSnapshot;
  try {
    profileSnapshot = await loadProfile(identity.uid);
  } catch {
    return {
      state: {
        status: 'verification-unavailable',
        user: null,
        message: 'Impossible de vérifier les droits administrateur pour le moment.',
      },
      shouldSignOut: false,
    };
  }

  const profile = profileSnapshot.data;
  if (!profileSnapshot.exists || profile?.['role'] !== 'admin') {
    return {
      state: {
        status: 'unauthorized',
        user: null,
        message: 'Ce compte ne dispose pas des droits administrateur.',
      },
      shouldSignOut: true,
    };
  }

  const fullName = [profile['firstName'], profile['lastName']]
    .filter((part): part is string => typeof part === 'string' && part.trim().length > 0)
    .join(' ');
  const profileFullName = typeof profile['fullName'] === 'string' ? profile['fullName'].trim() : '';
  if (loadMfa) {
    let mfa: AdminMfaEvidence;
    try {
      mfa = await loadMfa();
    } catch {
      return {
        state: { status: 'verification-unavailable', user: null, message: 'Impossible de vérifier la double authentification.' },
        shouldSignOut: false,
      };
    }
    if (!mfa.hasTotpEnrollment) {
      return {
        state: { status: 'mfa-enrollment-required', user: null, message: 'Activez la double authentification pour continuer.' },
        shouldSignOut: false,
      };
    }
    if (mfa.signInSecondFactor !== TotpMultiFactorGenerator.FACTOR_ID) {
      return {
        state: { status: 'mfa-sign-in-required', user: null, message: 'Reconnectez-vous avec votre second facteur.' },
        shouldSignOut: true,
      };
    }
  }
  return {
    state: {
      status: 'authenticated',
      user: {
        uid: identity.uid,
        email: identity.email ?? '',
        displayName:
          fullName || profileFullName || identity.displayName || identity.email || 'Admin',
        role: 'admin',
      },
      message: null,
    },
    shouldSignOut: false,
  };
}

export function mapMfaError(error: unknown): AdminAuthError {
  const code = (error as Partial<AuthError>)?.code;
  if (code === 'auth/invalid-verification-code' || code === 'auth/code-expired' || code === 'auth/invalid-mfa-pending-credential') {
    return new AdminAuthError('invalid-mfa-code', 'Code incorrect ou expiré. Réessayez.');
  }
  return mapFirebaseAuthError(error);
}

export function mapFirebaseAuthError(error: unknown): AdminAuthError {
  const code = (error as Partial<AuthError>)?.code;
  if (
    code === 'auth/invalid-credential' ||
    code === 'auth/invalid-email' ||
    code === 'auth/user-not-found' ||
    code === 'auth/wrong-password'
  ) {
    return new AdminAuthError('invalid-credentials', 'Email ou mot de passe incorrect.');
  }

  if (code === 'auth/too-many-requests') {
    return new AdminAuthError(
      'unavailable',
      'Trop de tentatives. Veuillez réessayer dans quelques instants.',
    );
  }

  if (code === 'auth/network-request-failed') {
    return new AdminAuthError(
      'unavailable',
      'Service de connexion indisponible. Vérifiez votre réseau puis réessayez.',
    );
  }

  return new AdminAuthError('unavailable', 'Connexion impossible. Veuillez réessayer.');
}
