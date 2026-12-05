import { ChangeDetectorRef, Component, OnDestroy, inject } from '@angular/core';
import { FormBuilder, ReactiveFormsModule, Validators } from '@angular/forms';
import { Router } from '@angular/router';

import { AdminAuthError, AuthService } from '../../core/services/auth.service';

@Component({
  selector: 'app-mfa-enrollment',
  standalone: true,
  imports: [ReactiveFormsModule],
  template: `
    <main class="mfa-page">
      <section class="mfa-panel">
        <h1>Activer la double authentification</h1>
        <p>Votre compte administrateur doit utiliser une application TOTP avant d’accéder à Axiora Admin.</p>
        @if (!setupKey) {
          <form [formGroup]="passwordForm" (ngSubmit)="start()" autocomplete="off">
            <label>Confirmez votre mot de passe
              <input type="password" formControlName="password" autocomplete="current-password" />
            </label>
            @if (errorMessage) { <p class="error" role="alert">{{ errorMessage }}</p> }
            <button type="submit" [disabled]="busy">{{ busy ? 'Préparation...' : 'Préparer mon authentificateur' }}</button>
          </form>
        } @else {
          <p>Ajoutez ce compte manuellement dans votre application d’authentification. Cette clé n’est affichée que pendant la configuration.</p>
          <p class="setup-key" aria-label="Clé de configuration TOTP">{{ setupKey }}</p>
          <form [formGroup]="codeForm" (ngSubmit)="finish()" autocomplete="off">
            <label>Code à 6 chiffres généré par l’application
              <input type="text" inputmode="numeric" formControlName="code" maxlength="6" autocomplete="off" />
            </label>
            @if (errorMessage) { <p class="error" role="alert">{{ errorMessage }}</p> }
            <button type="submit" [disabled]="busy">{{ busy ? 'Activation...' : 'Activer' }}</button>
          </form>
          <p>Après activation, reconnectez-vous et validez votre second facteur.</p>
        }
        <button type="button" class="secondary" (click)="cancel()">Annuler et se déconnecter</button>
      </section>
    </main>
  `,
  styleUrl: './mfa-page.component.scss',
})
export class MfaEnrollmentComponent implements OnDestroy {
  private readonly fb = inject(FormBuilder);
  private readonly auth = inject(AuthService);
  private readonly router = inject(Router);
  private readonly changeDetector = inject(ChangeDetectorRef);

  readonly passwordForm = this.fb.nonNullable.group({ password: ['', Validators.required] });
  readonly codeForm = this.fb.nonNullable.group({
    code: ['', [Validators.required, Validators.pattern(/^\d{6}$/)]],
  });
  setupKey = '';
  errorMessage = '';
  busy = false;

  async start(): Promise<void> {
    if (this.passwordForm.invalid || this.busy) return;
    this.busy = true;
    this.errorMessage = '';
    const password = this.passwordForm.controls.password.value;
    this.passwordForm.controls.password.reset();
    try {
      this.setupKey = await this.auth.beginTotpEnrollment(password);
    } catch (error) {
      this.errorMessage = error instanceof AdminAuthError ? error.message : 'Configuration impossible. Réessayez.';
    } finally {
      this.busy = false;
      this.changeDetector.markForCheck();
    }
  }

  async finish(): Promise<void> {
    if (this.codeForm.invalid || this.busy) return;
    this.busy = true;
    this.errorMessage = '';
    const code = this.codeForm.controls.code.value;
    this.codeForm.controls.code.reset();
    try {
      await this.auth.completeTotpEnrollment(code);
      this.setupKey = '';
      await this.router.navigate(['/login'], { replaceUrl: true });
    } catch (error) {
      this.errorMessage = error instanceof AdminAuthError ? error.message : 'Activation impossible. Réessayez.';
    } finally {
      this.busy = false;
      this.changeDetector.markForCheck();
    }
  }

  async cancel(): Promise<void> {
    this.ngOnDestroy();
    await this.auth.logout();
    await this.router.navigate(['/login'], { replaceUrl: true });
  }

  ngOnDestroy(): void {
    this.setupKey = '';
    this.passwordForm.controls.password.reset();
    this.codeForm.controls.code.reset();
    this.auth.cancelTotpEnrollment();
  }
}
