import { ConstatError } from './constats.js';

// Existing business rule: trim + Unicode uppercase; preserve separators and leading zeros.
// This is a lookup key, never authentication or proof that the caller owns the contract.
export function insuranceContract(value: unknown,
  unavailable = () => new ConstatError(409, 'Party B could not be securely associated')): { entered: string; normalized: string } {
  if (typeof value !== 'string') throw unavailable();
  const entered = value.trim();
  const normalized = entered.toUpperCase();
  if (!entered || normalized.length > 100 || /[\u0000-\u001f\u007f]/.test(entered)) {
    throw unavailable();
  }
  return { entered, normalized };
}
