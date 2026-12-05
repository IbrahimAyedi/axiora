import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { describe, expect, it, vi } from 'vitest';

import { AdminAuthError, AuthService } from '../../core/services/auth.service';
import { MfaChallengeComponent } from './mfa-challenge.component';
import { MfaEnrollmentComponent } from './mfa-enrollment.component';

describe('administrator MFA transient UI', () => {
  it('clears an invalid challenge code and permits a retry', async () => {
    const auth = {
      challengeFactors: () => [{ index: 0, label: 'Authenticator' }],
      completeMfaChallenge: vi.fn().mockRejectedValue(new AdminAuthError('invalid-mfa-code', 'Code incorrect.')),
      currentState: () => ({ status: 'mfa-challenge-required' }),
      cancelMfaChallenge: vi.fn(),
    };
    await TestBed.configureTestingModule({
      imports: [MfaChallengeComponent],
      providers: [provideRouter([{ path: 'login', children: [] }]), { provide: AuthService, useValue: auth }],
    }).compileComponents();
    const fixture = TestBed.createComponent(MfaChallengeComponent);
    const component = fixture.componentInstance;
    component.form.controls.code.setValue('123456');
    await component.submit();
    expect(auth.completeMfaChallenge).toHaveBeenCalledWith(0, '123456');
    expect(component.form.controls.code.value).toBe('');
    expect(component.errorMessage).toBe('Code incorrect.');
    await component.cancel();
    expect(auth.cancelMfaChallenge).toHaveBeenCalledOnce();
  });

  it('keeps enrollment setup material in component memory and clears it on destroy', async () => {
    const auth = {
      beginTotpEnrollment: vi.fn().mockResolvedValue('test-setup-key'),
      completeTotpEnrollment: vi.fn().mockResolvedValue(undefined),
      cancelTotpEnrollment: vi.fn(),
      logout: vi.fn().mockResolvedValue(undefined),
    };
    await TestBed.configureTestingModule({
      imports: [MfaEnrollmentComponent],
      providers: [provideRouter([]), { provide: AuthService, useValue: auth }],
    }).compileComponents();
    const fixture = TestBed.createComponent(MfaEnrollmentComponent);
    const component = fixture.componentInstance;
    component.passwordForm.controls.password.setValue('test-password');
    await component.start();
    expect(component.passwordForm.controls.password.value).toBe('');
    expect(component.setupKey).toBe('test-setup-key');
    component.codeForm.controls.code.setValue('123456');
    component.ngOnDestroy();
    expect(component.setupKey).toBe('');
    expect(component.codeForm.controls.code.value).toBe('');
    expect(auth.cancelTotpEnrollment).toHaveBeenCalledOnce();
  });
});
