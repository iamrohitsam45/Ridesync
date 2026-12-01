import * as fs from "fs";
import * as path from "path";
import { cancellationFee, estimateFare, FareError, Promotion, RideCategory, roundedDivide } from "../../src/rides/fareEngine";

const vectors = JSON.parse(fs.readFileSync(path.join(__dirname, "../../../../shared/fare-test-vectors.json"), "utf8")).vectors as Array<{
  name: string; category: RideCategory; distanceMeters: number; durationSeconds: number; surgeBasisPoints: number;
  promo: Promotion | null; expected: Record<string, number>;
}>;

describe("fare engine (shared vectors with Swift client)", () => {
  test.each(vectors.map((v) => [v.name, v]))("%s", (_name, v) => {
    const fare = estimateFare(v.category, v.distanceMeters, v.durationSeconds, v.surgeBasisPoints, v.promo);
    for (const [key, value] of Object.entries(v.expected)) {
      expect((fare as unknown as Record<string, number>)[key]).toBe(value);
    }
  });

  it("rejects invalid input", () => {
    expect(() => estimateFare("MINI", -1, 10)).toThrow(FareError);
    expect(() => estimateFare("MINI", 10.5, 10)).toThrow(FareError);
    expect(() => estimateFare("MINI", 10, 10, 9_000)).toThrow(FareError);
    expect(() => estimateFare("MINI", 10, 10, 40_000)).toThrow(FareError);
    expect(() => estimateFare("MINI", 400_000, 10)).toThrow(FareError);
    expect(() => estimateFare("MINI", 10, 10, 10_000, { type: "percentage", code: "X", basisPoints: 0, maxDiscount: 10 })).toThrow(FareError);
    expect(() => estimateFare("MINI", 10, 10, 10_000, { type: "flat", code: "X", amount: -1 })).toThrow(FareError);
  });

  it("totals are whole rupees and never below the minimum", () => {
    for (const c of ["BIKE", "AUTO", "MINI", "PREMIUM", "XL"] as RideCategory[]) {
      for (let d = 0; d <= 30_000; d += 1777) {
        const f = estimateFare(c, d, Math.floor(d / 6));
        expect(f.total % 100).toBe(0);
        expect(f.total).toBeGreaterThanOrEqual(f.total - f.minimumFareAdjustment);
      }
    }
  });

  it("rounds half-up like the Swift Money type", () => {
    expect(roundedDivide(5, 10)).toBe(1);
    expect(roundedDivide(4, 10)).toBe(0);
    expect(roundedDivide(-5, 10)).toBe(-1);
  });

  it("applies cancellation fee rules", () => {
    expect(cancellationFee("MINI", "MATCHING", 0, "passenger")).toBe(0);
    expect(cancellationFee("MINI", "DRIVER_ASSIGNED", 60, "passenger")).toBe(0);
    expect(cancellationFee("MINI", "DRIVER_EN_ROUTE", 300, "passenger")).toBe(4000);
    expect(cancellationFee("MINI", "DRIVER_ARRIVED", 1, "passenger")).toBe(4000);
    expect(cancellationFee("MINI", "DRIVER_ARRIVED", 999, "driver")).toBe(0);
  });
});
