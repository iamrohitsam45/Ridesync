/** Pure wallet rules (mirrors WalletLedger.swift); persisted inside Firestore transactions. */
export const MAX_TOP_UP = 1_000_000; // ₹10,000
export const MAX_BALANCE = 5_000_000; // ₹50,000

export type WalletTxKind = "TOP_UP" | "RIDE_PAYMENT" | "REFUND" | "CASHBACK";

export class WalletError extends Error {
  constructor(public readonly code: "insufficient_funds" | "invalid_amount" | "limit_exceeded", message: string) {
    super(message);
  }
}

export function applyWalletTransaction(balance: number, kind: WalletTxKind, amount: number): number {
  if (!Number.isSafeInteger(amount) || amount === 0) throw new WalletError("invalid_amount", "Invalid amount");
  switch (kind) {
    case "TOP_UP":
      if (amount < 0) throw new WalletError("invalid_amount", "Top-up must be positive");
      if (amount > MAX_TOP_UP || balance + amount > MAX_BALANCE) throw new WalletError("limit_exceeded", "Wallet limit exceeded");
      break;
    case "RIDE_PAYMENT":
      if (amount > 0) throw new WalletError("invalid_amount", "Payment must be a debit");
      if (balance + amount < 0) throw new WalletError("insufficient_funds", "Insufficient wallet balance");
      break;
    case "REFUND":
    case "CASHBACK":
      if (amount < 0) throw new WalletError("invalid_amount", "Credit must be positive");
      break;
  }
  return balance + amount;
}
