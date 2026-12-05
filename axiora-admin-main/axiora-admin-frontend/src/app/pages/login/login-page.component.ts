import { CommonModule } from '@angular/common';
import { ChangeDetectorRef, Component, inject } from '@angular/core';
import { FormBuilder, ReactiveFormsModule, Validators } from '@angular/forms';
import { Router } from '@angular/router';

import { AdminAuthError, AuthService } from '../../core/services/auth.service';

@Component({
  selector: 'app-login-page',
  standalone: true,
  imports: [CommonModule, ReactiveFormsModule],
  templateUrl: './login-page.component.html',
  styleUrl: './login-page.component.scss',
})
export class LoginPageComponent {
  private readonly fb = inject(FormBuilder);
  private readonly auth = inject(AuthService);
  private readonly router = inject(Router);
  private readonly changeDetector = inject(ChangeDetectorRef);

  loading = false;
  errorMessage = '';

  readonly form = this.fb.nonNullable.group({
    email: ['', [Validators.required, Validators.email]],
    password: ['', [Validators.required, Validators.minLength(6)]],
  });

  async submit(): Promise<void> {
    this.errorMessage = '';
    if (this.form.invalid) {
      this.form.markAllAsTouched();
      return;
    }

    this.loading = true;
    const { email, password } = this.form.getRawValue();

    try {
      await this.auth.login(email, password);
      await this.router.navigate(['/app']);
    } catch (error) {
      if (error instanceof AdminAuthError && error.kind === 'mfa-challenge-required') {
        this.form.controls.password.reset();
        await this.router.navigate(['/mfa/challenge'], { replaceUrl: true });
        return;
      }
      if (error instanceof AdminAuthError && error.kind === 'mfa-enrollment-required') {
        this.form.controls.password.reset();
        await this.router.navigate(['/mfa/enroll'], { replaceUrl: true });
        return;
      }
      this.errorMessage =
        error instanceof AdminAuthError ? error.message : 'Connexion impossible. Veuillez réessayer.';
    } finally {
      this.loading = false;
      this.changeDetector.markForCheck();
    }
  }

  control(name: 'email' | 'password') {
    return this.form.controls[name];
  }
}
