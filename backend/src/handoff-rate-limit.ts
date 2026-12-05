import { ConstatError } from './constats.js';

// No contract-lookup directory endpoint. Bound authenticated submission attempts as well.
export class HandoffRateLimit {
  private readonly attempts = new Map<string, { start: number; count: number }>();
  private readonly now: () => number;
  constructor(now = Date.now) { this.now = now; }
  check(actor: string): void {
    const now = this.now();
    for (const [key, entry] of this.attempts) if (now - entry.start >= 600_000) this.attempts.delete(key);
    const entry = this.attempts.get(actor);
    if (!entry && this.attempts.size >= 10_000) throw new ConstatError(429, 'Submission temporarily unavailable');
    if (entry && entry.count >= 30) throw new ConstatError(429, 'Too many submission attempts; retry later');
    this.attempts.set(actor, { start: entry?.start ?? now, count: (entry?.count ?? 0) + 1 });
  }
}
