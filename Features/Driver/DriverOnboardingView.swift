import PhotosUI
import SwiftUI
import UIKit
import RideSyncKit

/// Driver registration → vehicle registration → document upload → verification status.
struct DriverOnboardingView: View {
    @Environment(DependencyContainer.self) private var container
    let model: DriverHomeViewModel
    let onClose: () -> Void

    @State private var step = 0
    @State private var fullName = ""
    @State private var phone = ""
    @State private var license = ""
    @State private var make = ""
    @State private var vehicleModel = ""
    @State private var color = "White"
    @State private var registration = ""
    @State private var category: RideCategory = .mini
    @State private var year = 2022
    @State private var uploads: [String: Bool] = [:]
    @State private var pickerItems: [String: PhotosPickerItem] = [:]
    @State private var isBusy = false
    @State private var error: String?

    private let documents = ["Driving licence", "Vehicle RC", "Insurance"]

    var body: some View {
        Form {
            Section {
                ProgressView(value: Double(step + 1), total: 4).tint(RS.Colors.primary)
                Text(["Personal details", "Vehicle", "Documents", "Verification"][step]).font(RS.Typography.headline)
            }
            switch step {
            case 0: personal
            case 1: vehicle
            case 2: documentsSection
            default: status
            }
            if let error { Text(error).foregroundStyle(RS.Colors.error).font(.callout) }
        }
        .navigationTitle("Become a driver")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: onClose) } }
        .onAppear(perform: prefill)
    }

    private var personal: some View {
        Section {
            TextField("Full name", text: $fullName).textContentType(.name)
            TextField("Mobile number", text: $phone).keyboardType(.phonePad)
            TextField("Driving licence number", text: $license).textInputAutocapitalization(.characters)
            Button(isBusy ? "Saving…" : "Continue") { Task { await savePersonal() } }.disabled(isBusy)
        } footer: {
            Text("Licence format e.g. KA0120190012345")
        }
    }

    private var vehicle: some View {
        Section {
            Picker("Category", selection: $category) {
                ForEach(RideCategory.allCases) { Text($0.displayName).tag($0) }
            }
            TextField("Make (e.g. Maruti Suzuki)", text: $make)
            TextField("Model (e.g. Dzire)", text: $vehicleModel)
            TextField("Colour", text: $color)
            TextField("Registration (e.g. KA01AB1234)", text: $registration).textInputAutocapitalization(.characters)
            Stepper("Year: \(String(year))", value: $year, in: 2005...2026)
            Button(isBusy ? "Saving…" : "Continue") { Task { await saveVehicle() } }.disabled(isBusy || make.isEmpty || vehicleModel.isEmpty)
        }
    }

    private var documentsSection: some View {
        Section {
            ForEach(documents, id: \.self) { name in
                HStack {
                    Label(name, systemImage: uploads[name] == true ? "checkmark.circle.fill" : "doc.badge.plus")
                        .foregroundStyle(uploads[name] == true ? RS.Colors.success : RS.Colors.textPrimary)
                    Spacer()
                    PhotosPicker(selection: Binding(get: { pickerItems[name] }, set: { item in
                        pickerItems[name] = item
                        if let item { Task { await upload(name: name, item: item) } }
                    }), matching: .images) {
                        Text(uploads[name] == true ? "Replace" : "Upload")
                    }
                }
            }
            if container.isDemo {
                Button("Use sample documents (demo)") {
                    Task { for name in documents { await uploadSample(name: name) } }
                }
            }
            Button("Submit for verification") { step = 3; Task { await model.loadProfile() } }
                .disabled(uploads.values.filter { $0 }.count < 2)
        } footer: {
            Text("Documents are stored privately and visible only to you and RideSync verification staff. JPEG, max 10 MB.")
        }
    }

    private var status: some View {
        Section {
            let verification = model.profile?.verificationStatus ?? .pending
            Label(verification == .verified ? "Verified — you can go online" : "Verification pending",
                  systemImage: verification == .verified ? "checkmark.seal.fill" : "hourglass")
                .foregroundStyle(verification == .verified ? RS.Colors.success : RS.Colors.warning)
            if container.isDemo {
                Text("Demo mode: verification is simulated and approved automatically after documents are uploaded.").font(.caption)
            } else {
                Text("An administrator reviews your documents (callable `verifyDriver`). You'll be notified when done.").font(.caption)
            }
            Button("Done", action: onClose)
        }
    }

    private func prefill() {
        if let profile = model.profile {
            fullName = profile.fullName
            phone = profile.phone
            license = profile.licenseNumber
            for doc in profile.uploadedDocuments { uploads[doc] = true }
            if let v = profile.vehicle {
                make = v.make; vehicleModel = v.model; color = v.color; registration = v.registrationNumber; category = v.category; year = v.year
                step = profile.uploadedDocuments.count >= 2 ? 3 : 2
            } else {
                step = 1
            }
        } else {
            fullName = model.user.fullName
            phone = model.user.phone ?? ""
        }
    }

    private func savePersonal() async {
        await run {
            let profile = try await container.drivers.registerDriver(fullName: fullName, phone: phone, licenseNumber: license)
            model.profileUpdated(profile)
            step = 1
        }
    }

    private func saveVehicle() async {
        await run {
            let vehicle = Vehicle(id: model.user.id, make: make, model: vehicleModel, color: color, registrationNumber: registration, category: category, year: year)
            let profile = try await container.drivers.registerVehicle(vehicle)
            model.profileUpdated(profile)
            step = 2
        }
    }

    private func upload(name: String, item: PhotosPickerItem) async {
        await run {
            guard let data = try await item.loadTransferable(type: Data.self) else { throw AppError.validation("Couldn't read that image.") }
            let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.6) ?? data
            try await container.drivers.uploadDocument(name: name, data: jpeg)
            uploads[name] = true
        }
    }

    private func uploadSample(name: String) async {
        await run {
            try await container.drivers.uploadDocument(name: name, data: Data(repeating: 0xFF, count: 2_048))
            uploads[name] = true
        }
    }

    private func run(_ work: () async throws -> Void) async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await work()
            error = nil
        } catch {
            self.error = AppError.from(error).errorDescription
        }
    }
}
