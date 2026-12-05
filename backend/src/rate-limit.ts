interface Bucket { attempts: number; startedAt: number }
export interface RateLimitDecision {
  allowed: boolean;
  retryAfterSeconds: number;
  release: () => void;
}

// Single-instance budgets charged synchronously before parsing/password work.
export class AuthRateLimiter {
  private readonly peers = new Map<string, Bucket>();
  private global: Bucket | undefined;
  private active = 0;

  private readonly perPeer: number;
  private readonly windowMs: number;
  private readonly total: number;
  private readonly maxPeers: number;
  private readonly maxConcurrent: number;
  constructor(perPeer = 10, windowMs = 60_000, total = 30, maxPeers = 256, maxConcurrent = 2) {
    this.perPeer = perPeer; this.windowMs = windowMs; this.total = total;
    this.maxPeers = maxPeers; this.maxConcurrent = maxConcurrent;
  }

  acquire(peer: string, now = performance.now()): RateLimitDecision {
    for (const [key, bucket] of this.peers) {
      if (now - bucket.startedAt >= this.windowMs) this.peers.delete(key);
    }
    if (!this.global || now - this.global.startedAt >= this.windowMs) {
      this.global = { attempts: 0, startedAt: now };
    }
    const bucket = this.peers.get(peer);
    const blockedUntil = Math.max(
      this.global.attempts >= this.total ? this.global.startedAt + this.windowMs : now,
      bucket && bucket.attempts >= this.perPeer ? bucket.startedAt + this.windowMs : now
    );
    if (blockedUntil > now || this.active >= this.maxConcurrent
        || (!bucket && this.peers.size >= this.maxPeers)) {
      return { allowed: false, retryAfterSeconds: Math.max(1, Math.ceil((blockedUntil - now) / 1000)), release() {} };
    }
    const current = bucket ?? { attempts: 0, startedAt: now };
    current.attempts++;
    this.peers.set(peer, current);
    this.global.attempts++;
    this.active++;
    let released = false;
    return {
      allowed: true, retryAfterSeconds: 0,
      release: () => { if (!released) { released = true; this.active--; } }
    };
  }
}
