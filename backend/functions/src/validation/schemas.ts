import { z } from "zod";

const lat = z.number().finite().min(-90).max(90);
const lng = z.number().finite().min(-180).max(180);
export const placeSchema = z.object({
  name: z.string().trim().min(1).max(120),
  address: z.string().trim().max(300),
  lat,
  lng,
}).strict();

export const categorySchema = z.enum(["BIKE", "AUTO", "MINI", "PREMIUM", "XL"]);
export const paymentMethodSchema = z.enum(["UPI", "CARD", "CASH", "WALLET"]);
const id = z.string().regex(/^[A-Za-z0-9_-]{1,128}$/);
const idempotencyKey = z.string().uuid();

export const initializeUserProfileSchema = z.object({
  fullName: z.string().trim().min(2).max(80),
  role: z.enum(["passenger", "driver"]), // admin is never self-assignable
  phone: z.string().regex(/^\+91[6-9]\d{9}$/).optional(),
  acceptedTerms: z.literal(true),
}).strict();

export const estimateFareSchema = z.object({
  pickup: placeSchema,
  destination: placeSchema,
  distanceMeters: z.number().int().min(0).max(300_000),
  durationSeconds: z.number().int().min(0).max(36_000),
  promoCode: z.string().trim().toUpperCase().max(20).optional(),
}).strict();

export const createRideSchema = estimateFareSchema.extend({
  category: categorySchema,
  paymentMethod: paymentMethodSchema,
  idempotencyKey,
}).strict();

export const rideIdSchema = z.object({ rideId: id }).strict();
export const cancelRideSchema = z.object({ rideId: id, reason: z.string().trim().max(200).optional() }).strict();
export const verifyOtpSchema = z.object({ rideId: id, code: z.string().regex(/^\d{4}$/) }).strict();
export const nearbyDriversSchema = z.object({ lat, lng, category: categorySchema.optional() }).strict();

export const registerDriverSchema = z.object({
  fullName: z.string().trim().min(2).max(80),
  phone: z.string().regex(/^\+91[6-9]\d{9}$/),
  licenseNumber: z.string().trim().toUpperCase().regex(/^[A-Z]{2}[0-9]{2}[0-9A-Z]{9,13}$/),
}).strict();

export const registerVehicleSchema = z.object({
  make: z.string().trim().min(1).max(40),
  model: z.string().trim().min(1).max(40),
  color: z.string().trim().min(1).max(20),
  registrationNumber: z.string().trim().toUpperCase().regex(/^([A-Z]{2}[0-9]{1,2}[A-Z]{0,3}[0-9]{4}|[0-9]{2}BH[0-9]{4}[A-Z]{1,2})$/),
  category: categorySchema,
  year: z.number().int().min(2005).max(2030),
}).strict();

export const verifyDriverSchema = z.object({ driverId: id, decision: z.enum(["VERIFIED", "REJECTED"]), note: z.string().max(300).optional() }).strict();

export const createPaymentSchema = z.object({ rideId: id, method: paymentMethodSchema, idempotencyKey }).strict();
export const confirmPaymentSchema = z.object({
  paymentId: id,
  /** Sandbox only: lets the demo panel exercise the failure path. Ignored for CASH and WALLET. */
  simulateFailure: z.boolean().optional(),
}).strict();
export const refundSchema = z.object({ paymentId: id, reason: z.string().trim().min(3).max(300) }).strict();
export const topUpSchema = z.object({ amount: z.number().int().min(100).max(1_000_000), idempotencyKey }).strict();

export const ratingSchema = z.object({
  rideId: id,
  stars: z.number().int().min(1).max(5),
  tags: z.array(z.string().max(30)).max(6).default([]),
  comment: z.string().trim().max(500).optional(),
}).strict();

export const promoSchema = z.object({ code: z.string().trim().toUpperCase().regex(/^[A-Z0-9]{3,20}$/) }).strict();
export const supportTicketSchema = z.object({
  rideId: id.optional(),
  category: z.enum(["SAFETY", "PAYMENT", "DRIVER_BEHAVIOUR", "LOST_ITEM", "APP_ISSUE", "OTHER"]),
  message: z.string().trim().min(10).max(2000),
}).strict();
export const earningsSchema = z.object({ fromMs: z.number().int().nonnegative(), toMs: z.number().int().positive() }).strict()
  .refine((v) => v.toMs > v.fromMs && v.toMs - v.fromMs <= 366 * 86_400_000, "Invalid range");
