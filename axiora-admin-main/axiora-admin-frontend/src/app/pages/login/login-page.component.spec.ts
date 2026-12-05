import { TestBed } from '@angular/core/testing';
import { provideRouter } from '@angular/router';
import { describe, expect, it, vi } from 'vitest';

import { AdminAuthError, AuthService } from '../../core/services/auth.service';
import { LoginPageComponent } from './login-page.component';

describe('LoginPageComponent', () => {
  it('renders an admin-denial message and clears loading', async () => {
    const auth = {
      login: vi.fn().mockRejectedValue(
        new AdminAuthError('unauthorized', 'Ce compte ne dispose pas des droits administrateur.'),
      ),
    };
    await TestBed.configureTestingModule({
      imports: [LoginPageComponent],
      providers: [provideRouter([]), { provide: AuthService, useValue: auth }],
    }).compileComponents();
    const fixture = TestBed.createComponent(LoginPageComponent);
    const component = fixture.componentInstance;
    component.form.setValue({
      email: 'user.step1@example.test',
      password: 'EmulatorOnly!234',
    });

    await component.submit();
    fixture.detectChanges();

    expect(component.loading).toBe(false);
    expect(fixture.nativeElement.querySelector('.error')?.textContent).toContain(
      'droits administrateur',
    );
  });
});
