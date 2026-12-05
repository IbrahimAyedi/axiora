import { Component, inject } from '@angular/core';
import { Router } from '@angular/router';

import { AuthService } from '../../core/services/auth.service';

@Component({
  selector: 'app-access-denied',
  standalone: true,
  template: `
    <main class="denied">
      <section>
        <span>Axiora Admin</span>
        <h1>Accès administrateur refusé</h1>
        <p>{{ message }}</p>
        <button type="button" (click)="returnToLogin()">Retour à la connexion</button>
      </section>
    </main>
  `,
  styles: `
    .denied {
      min-height: 100vh;
      display: grid;
      place-items: center;
      padding: 2rem;
      background: #081525;
      color: #f8fafc;
      text-align: center;
    }
    section { max-width: 34rem; }
    span { color: #38bdf8; font-weight: 800; letter-spacing: 0.14em; text-transform: uppercase; }
    h1 { margin: 1rem 0 0.75rem; font-size: clamp(2rem, 6vw, 3.5rem); }
    p { color: #b7c5d6; line-height: 1.7; }
    button {
      margin-top: 1rem;
      border: 0;
      border-radius: 0.75rem;
      padding: 0.8rem 1.2rem;
      background: #0ea5e9;
      color: #fff;
      font-weight: 800;
      cursor: pointer;
    }
  `,
})
export class AccessDeniedComponent {
  private readonly auth = inject(AuthService);
  private readonly router = inject(Router);

  get message(): string {
    return (
      this.auth.currentState().message ??
      'Le profil Firebase de ce compte ne possède pas le rôle admin requis.'
    );
  }

  async returnToLogin(): Promise<void> {
    await this.auth.logout();
    await this.router.navigate(['/login'], { replaceUrl: true });
  }
}
