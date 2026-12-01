/** Mirrors Packages/RideSyncKit/Sources/RideSyncKit/RideStateMachine.swift. */
export type RideStatus =
  | "REQUESTED" | "MATCHING" | "DRIVER_ASSIGNED" | "DRIVER_EN_ROUTE" | "DRIVER_ARRIVED"
  | "IN_PROGRESS" | "COMPLETED" | "PAYMENT_PENDING" | "PAID" | "CANCELLED" | "EXPIRED" | "MATCH_FAILED";

export type RideActor = "passenger" | "driver" | "system" | "admin";

export const ALL_STATUSES: RideStatus[] = [
  "REQUESTED", "MATCHING", "DRIVER_ASSIGNED", "DRIVER_EN_ROUTE", "DRIVER_ARRIVED",
  "IN_PROGRESS", "COMPLETED", "PAYMENT_PENDING", "PAID", "CANCELLED", "EXPIRED", "MATCH_FAILED",
];
export const ALL_ACTORS: RideActor[] = ["passenger", "driver", "system", "admin"];

const CANCELLERS_PRE_ASSIGN: RideActor[] = ["passenger", "system", "admin"];
const CANCELLERS_POST_ASSIGN: RideActor[] = ["passenger", "driver", "system", "admin"];

export const TRANSITIONS: Partial<Record<RideStatus, Partial<Record<RideStatus, RideActor[]>>>> = {
  REQUESTED: { MATCHING: ["system"], CANCELLED: CANCELLERS_PRE_ASSIGN },
  MATCHING: { DRIVER_ASSIGNED: ["system", "driver"], MATCH_FAILED: ["system"], EXPIRED: ["system"], CANCELLED: CANCELLERS_PRE_ASSIGN },
  DRIVER_ASSIGNED: { DRIVER_EN_ROUTE: ["driver", "system"], CANCELLED: CANCELLERS_POST_ASSIGN },
  DRIVER_EN_ROUTE: { DRIVER_ARRIVED: ["driver"], CANCELLED: CANCELLERS_POST_ASSIGN },
  DRIVER_ARRIVED: { IN_PROGRESS: ["driver"], CANCELLED: CANCELLERS_POST_ASSIGN },
  IN_PROGRESS: { COMPLETED: ["driver"], CANCELLED: ["admin"] },
  COMPLETED: { PAYMENT_PENDING: ["system"] },
  PAYMENT_PENDING: { PAID: ["system", "admin"] },
};

export const TERMINAL: ReadonlySet<RideStatus> = new Set(["PAID", "CANCELLED", "EXPIRED", "MATCH_FAILED"]);
export const ACTIVE: ReadonlySet<RideStatus> = new Set([
  "REQUESTED", "MATCHING", "DRIVER_ASSIGNED", "DRIVER_EN_ROUTE", "DRIVER_ARRIVED", "IN_PROGRESS",
]);
export const MESSAGING_ALLOWED: ReadonlySet<RideStatus> = new Set([
  "DRIVER_ASSIGNED", "DRIVER_EN_ROUTE", "DRIVER_ARRIVED", "IN_PROGRESS",
]);

export class TransitionError extends Error {
  constructor(public readonly code: "terminal" | "invalid" | "actor", message: string) {
    super(message);
  }
}

export function canTransition(from: RideStatus, to: RideStatus, actor: RideActor): boolean {
  return TRANSITIONS[from]?.[to]?.includes(actor) ?? false;
}

export function assertTransition(from: RideStatus, to: RideStatus, actor: RideActor): RideStatus {
  if (TERMINAL.has(from)) throw new TransitionError("terminal", `Ride is already ${from}`);
  const allowed = TRANSITIONS[from]?.[to];
  if (!allowed) throw new TransitionError("invalid", `Cannot move ride from ${from} to ${to}`);
  if (!allowed.includes(actor)) throw new TransitionError("actor", `${actor} may not move ride from ${from} to ${to}`);
  return to;
}
