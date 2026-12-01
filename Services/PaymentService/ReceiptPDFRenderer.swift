import PDFKit
import SwiftUI
import UIKit
import RideSyncKit

/// Renders a ride receipt to an A4 PDF on-device (UIGraphicsPDFRenderer) and previews it with PDFKit.
enum ReceiptPDFRenderer {
    static func render(_ receipt: RideReceipt) throws -> URL {
        let ride = receipt.ride
        let fare = ride.finalFare ?? ride.estimatedFare
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: {
            let format = UIGraphicsPDFRendererFormat()
            format.documentInfo = [kCGPDFContextTitle as String: "RideSync Receipt \(receipt.receiptNumber)", kCGPDFContextCreator as String: "RideSync"]
            return format
        }())

        let data = renderer.pdfData { context in
            context.beginPage()
            let margin: CGFloat = 48
            var y: CGFloat = margin

            let brand = UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1)
            UIColor(red: 0.043, green: 0.067, blue: 0.125, alpha: 1).setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: page.width, height: 110))
            draw("RideSync", at: CGPoint(x: margin, y: 34), font: .systemFont(ofSize: 30, weight: .bold), color: .white)
            draw("Your Ride. Your Way.", at: CGPoint(x: margin, y: 72), font: .systemFont(ofSize: 13), color: UIColor.white.withAlphaComponent(0.7))
            draw("RECEIPT", at: CGPoint(x: page.width - margin - 80, y: 44), font: .systemFont(ofSize: 16, weight: .semibold), color: brand)
            y = 140

            draw("Receipt no. \(receipt.receiptNumber)", at: CGPoint(x: margin, y: y), font: .systemFont(ofSize: 12, weight: .semibold))
            draw(Formatters.dateTime.string(from: receipt.issuedAt), at: CGPoint(x: page.width - margin - 160, y: y), font: .systemFont(ofSize: 12))
            y += 30

            for (label, value) in [
                ("Pickup", ride.pickup.name),
                ("Destination", ride.destination.name),
                ("Category", ride.category.displayName),
                ("Driver", ride.driver.map { "\($0.name) · \($0.vehicle.registrationNumber)" } ?? "—"),
                ("Distance", Formatters.distance(Double(fare.distanceMeters))),
                ("Payment", "\(ride.paymentMethod.displayName) · \(ride.paymentStatus?.rawValue.capitalized ?? "Pending")")
            ] {
                draw(label, at: CGPoint(x: margin, y: y), font: .systemFont(ofSize: 12), color: .gray)
                draw(value, at: CGPoint(x: margin + 120, y: y), font: .systemFont(ofSize: 12, weight: .medium))
                y += 22
            }

            y += 14
            UIColor.lightGray.setFill()
            UIRectFill(CGRect(x: margin, y: y, width: page.width - margin * 2, height: 0.5))
            y += 18

            var lines: [(String, Money)] = [("Base fare", fare.baseFare), ("Distance charge", fare.distanceCharge), ("Time charge", fare.timeCharge)]
            if fare.surgeCharge > .zero { lines.append(("Surge", fare.surgeCharge)) }
            lines.append(("Booking fee", fare.bookingFee))
            if fare.discount > .zero { lines.append(("Discount \(fare.promoCode ?? "")", Money(minorUnits: -fare.discount.minorUnits))) }
            if fare.minimumFareAdjustment > .zero { lines.append(("Minimum fare adjustment", fare.minimumFareAdjustment)) }
            if ride.status == .cancelled, let fee = ride.cancellationFee { lines = [("Cancellation fee", fee)] }

            for (label, amount) in lines {
                draw(label, at: CGPoint(x: margin, y: y), font: .systemFont(ofSize: 12))
                drawRight(amount.formatted, rightX: page.width - margin, y: y, font: .systemFont(ofSize: 12))
                y += 22
            }
            y += 8
            draw("Total paid", at: CGPoint(x: margin, y: y), font: .systemFont(ofSize: 16, weight: .bold))
            drawRight(ride.payableAmount.formatted, rightX: page.width - margin, y: y, font: .systemFont(ofSize: 16, weight: .bold), color: brand)
            y += 50

            let footer = ride.routeIsSimulated
                ? "Demo receipt — generated in RideSync Demo mode. No real payment was processed."
                : "Fares are calculated by the RideSync server. Sandbox payments do not move real money."
            draw(footer, at: CGPoint(x: margin, y: page.height - 60), font: .systemFont(ofSize: 10), color: .gray)
        }

        guard PDFDocument(data: data) != nil else { throw AppError.server("Could not create the receipt PDF.") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RideSync-\(receipt.receiptNumber).pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func draw(_ text: String, at point: CGPoint, font: UIFont, color: UIColor = .black) {
        (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: color])
    }

    private static func drawRight(_ text: String, rightX: CGFloat, y: CGFloat, font: UIFont, color: UIColor = .black) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: CGPoint(x: rightX - size.width, y: y), withAttributes: attributes)
    }
}

/// PDFKit preview.
struct PDFPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
    }
}
