/** RideSync Cloud Functions entry point (region asia-south1). */
export { initializeUserProfile, registerDriver, registerVehicle, verifyDriver, deleteUserAccount } from "./auth/profile";
export {
  estimateRideFare, findNearbyDrivers, createRideRequest, acceptRideRequest, rejectRideRequest, beginPickup,
  confirmDriverArrival, verifyRideOTP, startRide, completeRide, cancelRide,
} from "./rides/callables";
export { expireRideOffers, cleanupStaleDriverLocations } from "./matching/scheduled";
export { createSandboxPayment, confirmSandboxPayment, processRefund, topUpWallet, generateRideReceipt } from "./payments/callables";
export { validatePromoCode } from "./payments/promo";
export { sendRideNotification, sendChatNotification } from "./notifications/triggers";
export { calculateDriverEarnings, submitDriverRating, createSupportTicket } from "./earnings/callables";
export { aiSupportAssistant } from "./ai/assistant";
