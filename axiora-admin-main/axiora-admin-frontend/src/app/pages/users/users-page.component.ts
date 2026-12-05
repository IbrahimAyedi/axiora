import { CommonModule } from '@angular/common';
import { ChangeDetectorRef, Component, OnDestroy, OnInit, inject } from '@angular/core';
import { FormBuilder, ReactiveFormsModule } from '@angular/forms';
import { ActivatedRoute, Router } from '@angular/router';
import { Subscription } from 'rxjs';

import { AdminUserRole, AdminUserView } from '../../core/models/admin-user.model';
import {
  AdminUserDirectoryService,
  UserDirectoryError,
} from '../../core/services/admin-user-directory.service';

@Component({
  selector: 'app-users-page',
  standalone: true,
  imports: [CommonModule, ReactiveFormsModule],
  templateUrl: './users-page.component.html',
  styleUrl: './users-page.component.scss',
})
export class UsersPageComponent implements OnInit, OnDestroy {
  private readonly directory = inject(AdminUserDirectoryService);
  private readonly route = inject(ActivatedRoute);
  private readonly router = inject(Router);
  private readonly fb = inject(FormBuilder);
  private readonly cdr = inject(ChangeDetectorRef);
  private readonly subscriptions = new Subscription();
  loading = true;
  error: UserDirectoryError | null = null;
  limited = false;
  users: readonly AdminUserView[] = [];
  selectedId: string | null = null;
  currentPage = 1;
  readonly pageSize = 10;
  readonly filtersForm = this.fb.nonNullable.group({ search: '', role: '' });

  ngOnInit(): void {
    this.subscriptions.add(
      this.route.paramMap.subscribe((params) => {
        this.selectedId = params.get('userId');
        this.cdr.markForCheck();
      }),
    );
    this.subscriptions.add(
      this.directory.watch().subscribe((state) => {
        this.loading = state.loading;
        this.error = state.error;
        this.limited = state.limited;
        this.users = state.data;
        this.cdr.markForCheck();
      }),
    );
  }
  ngOnDestroy(): void {
    this.subscriptions.unsubscribe();
  }
  get selectedUser(): AdminUserView | null {
    return this.users.find((user) => user.id === this.selectedId) ?? null;
  }
  filteredUsers(): readonly AdminUserView[] {
    const { search, role } = this.filtersForm.getRawValue();
    const needle = search.trim().toLocaleLowerCase('fr');
    return this.users.filter((user) => {
      const searchable = [user.id, user.displayName, user.email, user.phone, user.insuranceNumber]
        .filter(Boolean)
        .join(' ')
        .toLocaleLowerCase('fr');
      return (!role || user.role === role) && (!needle || searchable.includes(needle));
    });
  }
  paginatedUsers(): readonly AdminUserView[] {
    const start = (this.currentPage - 1) * this.pageSize;
    return this.filteredUsers().slice(start, start + this.pageSize);
  }
  totalPages(): number {
    return Math.max(1, Math.ceil(this.filteredUsers().length / this.pageSize));
  }
  applyFilters(): void {
    this.currentPage = 1;
  }
  resetFilters(): void {
    this.filtersForm.reset({ search: '', role: '' });
    this.currentPage = 1;
  }
  setPage(page: number): void {
    this.currentPage = Math.min(Math.max(page, 1), this.totalPages());
  }
  selectUser(id: string): void {
    void this.router.navigate(['/app/users', id]);
  }
  closeDetail(): void {
    void this.router.navigate(['/app/users']);
  }
  retry(): void {
    this.directory.retry();
  }
  roleLabel(role: AdminUserRole): string {
    return {
      admin: 'Administrateur',
      user: 'Utilisateur',
      unassigned: 'Non attribué',
      unknown: 'Rôle inconnu',
    }[role];
  }
  dateLabel(value: Date | null): string {
    return value
      ? new Intl.DateTimeFormat('fr-TN', { dateStyle: 'medium', timeStyle: 'short' }).format(value)
      : 'Non renseignée';
  }
}
