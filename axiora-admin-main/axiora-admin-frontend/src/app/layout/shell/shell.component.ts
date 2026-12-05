import { CommonModule } from '@angular/common';
import { Component, inject } from '@angular/core';
import { Router, RouterLink, RouterLinkActive, RouterOutlet } from '@angular/router';

import { AuthService } from '../../core/services/auth.service';
import { FastifyAdminSession } from '../../core/services/fastify-admin.providers';
import { AdminNotificationService } from '../../core/services/admin-notification.service';

@Component({
  selector: 'app-shell',
  standalone: true,
  imports: [CommonModule, RouterLink, RouterLinkActive, RouterOutlet],
  templateUrl: './shell.component.html',
  styleUrl: './shell.component.scss',
})
export class ShellComponent {
  private readonly auth = inject(AuthService);
  private readonly router = inject(Router);

  readonly fastifyMode = this.auth instanceof FastifyAdminSession;
  readonly user$ = this.auth.currentUser$;
  readonly notificationState$ = inject(AdminNotificationService).watch();
  menuOpen = false;

  async logout(): Promise<void> {
    await this.auth.logout();
    await this.router.navigate(['/login'], { replaceUrl: true });
  }
}
