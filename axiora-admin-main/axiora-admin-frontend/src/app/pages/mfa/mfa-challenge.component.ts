import { ChangeDetectorRef, Component, inject } from '@angular/core';
import { FormBuilder, ReactiveFormsModule, Validators } from '@angular/forms';
import { Router } from '@angular/router';

import { AdminAuthError, AuthService } from '../../core/services/auth.service';

@Component({
  selector: 'app-mfa-challenge',
  standalone: true,
  imports: [ReactiveFormsModule],
  template: `
    <main class="mfa-page">
      <section class="mfa-panel">
        <h1>Double authentification</h1>
        <p>Saisissez le code à 6 chiffres de votre application d’authentification.</p>
        <form [formGroup]="form" (ngSubmit)="submit()" autocomplete="off">
          @if (factors.length > 1) {
            <label>Facteur
              <select formControlName="factorIndex">
                @for (factor of factors; track factor.index) {
                  <option [value]="factor.index">{{ factor.label }}</option>
                }
              </select>
            </label>
          }
          <label>Code temporaire
            <input type="text" inputmode="numeric" formControlName="code" maxlength="6" autocomplete="off" />
          </label>
          @if (errorMessage) { <p class="error" role="alert">{{ errorMessage }}</p> }
          <button type="submit" [disabled]="busy">{{ busy ? 'Vérification...' : 'Vérifier' }}</button>
          <button type="button" class="secondary" (click)="cancel()">Annuler</button>
        </form>
      </section>
    </main>
  `,
  styleUrl: './mfa-page.component.scss',
})
export class MfaChallengeComponent {
  private readonly fb = inject(FormBuilder);
  private readonly auth = inject(AuthService);
  private readonly router = inject(Router);
  private readonly changeDetector = inject(ChangeDetectorRef);

  readonly factors = this.auth.challengeFactors();
  readonly form = this.fb.nonNullable.group({
    factorIndex: [this.factors[0]?.index ?? 0],
    code: ['', [Validators.required, Validators.pattern(/^\d{6}$/)]],
  });
  busy = false;
  errorMessage = '';

  async submit(): Promise<void> {
    if (this.form.invalid || this.busy) {
      this.form.markAllAsTouched();
      return;
    }
    this.busy = true;
    this.errorMessage = '';
    const { factorIndex, code } = this.form.getRawValue();
    this.form.controls.code.reset();
    try {
      await this.auth.completeMfaChallenge(Number(factorIndex), code);
      await this.router.navigate(['/app'], { replaceUrl: true });
    } catch (error) {
      this.errorMessage = error instanceof AdminAuthError ? error.message : 'Vérification impossible. Réessayez.';
      if (this.auth.currentState().status !== 'mfa-challenge-required') {
        await this.router.navigate(['/login'], { replaceUrl: true });
      }
    } finally {
      this.busy = false;
      this.changeDetector.markForCheck();
    }
  }

  async cancel(): Promise<void> {
    this.form.controls.code.reset();
    this.auth.cancelMfaChallenge();
    await this.router.navigate(['/login'], { replaceUrl: true });
  }
}
