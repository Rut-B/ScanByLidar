import SwiftUI

struct ContentView: View {
    @StateObject private var sessionManager = ARSessionManager()
    @State private var showExportSheet = false
    @State private var showAlert = false
    @State private var alertMessage = ""
    @State private var isExporting = false
    @State private var exportedURLs: [URL] = []

    var body: some View {
        ZStack {
            // AR Camera View
            ARScannerView(sessionManager: sessionManager)
                .ignoresSafeArea()

            // UI Overlay
            VStack {
                // Top bar
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("LiDAR Scanner")
                            .font(.headline)
                            .foregroundColor(.white)
                        Text(statusText)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.8))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))

                    Spacer()

                    // Point count
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(sessionManager.personPointCount)")
                            .font(.title2)
                            .fontWeight(.bold)
                            .foregroundColor(.white)
                        Text("נקודות")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.7))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(.horizontal)
                .padding(.top, 8)

                Spacer()

                // Person detection indicator
                if sessionManager.isPersonDetected {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(.green)
                            .frame(width: 10, height: 10)
                        Text("אדם זוהה")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.green.opacity(0.3), in: Capsule())
                    .overlay(Capsule().stroke(.green.opacity(0.5), lineWidth: 1))
                    .padding(.bottom, 8)
                }

                // Bottom controls
                HStack(spacing: 24) {
                    // Reset button
                    Button(action: {
                        sessionManager.resetScan()
                    }) {
                        VStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.title2)
                            Text("איפוס")
                                .font(.caption2)
                        }
                        .foregroundColor(.white)
                        .frame(width: 70, height: 70)
                        .background(.ultraThinMaterial, in: Circle())
                    }

                    // Scan button
                    Button(action: {
                        if sessionManager.isScanning {
                            sessionManager.stopScanning()
                        } else {
                            sessionManager.startScanning()
                        }
                    }) {
                        ZStack {
                            Circle()
                                .fill(sessionManager.isScanning ? .red : .white)
                                .frame(width: 80, height: 80)
                            Circle()
                                .stroke(.white, lineWidth: 4)
                                .frame(width: 88, height: 88)
                            if sessionManager.isScanning {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(.white)
                                    .frame(width: 28, height: 28)
                            } else {
                                Image(systemName: "viewfinder")
                                    .font(.title)
                                    .foregroundColor(.black)
                            }
                        }
                    }

                    // Export button
                    Button(action: {
                        exportScan()
                    }) {
                        VStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.title2)
                            Text("ייצוא")
                                .font(.caption2)
                        }
                        .foregroundColor(sessionManager.personPointCount > 0 ? .white : .white.opacity(0.4))
                        .frame(width: 70, height: 70)
                        .background(.ultraThinMaterial, in: Circle())
                    }
                    .disabled(sessionManager.personPointCount == 0 || isExporting)
                }
                .padding(.bottom, 30)
            }

            // Loading overlay
            if isExporting {
                Color.black.opacity(0.5)
                    .ignoresSafeArea()
                VStack(spacing: 16) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(1.5)
                    Text("מייצא קבצים...")
                        .foregroundColor(.white)
                        .font(.headline)
                }
            }
        }
        .alert("הודעה", isPresented: $showAlert) {
            Button("אישור", role: .cancel) { }
        } message: {
            Text(alertMessage)
        }
        .sheet(isPresented: $showExportSheet) {
            if !exportedURLs.isEmpty {
                ShareSheet(urls: exportedURLs)
            }
        }
    }

    private var statusText: String {
        if sessionManager.isScanning {
            return "סורק... כוון את המצלמה לאדם"
        } else if sessionManager.personPointCount > 0 {
            return "הסריקה הושלמה"
        } else {
            return "לחץ על כפתור הסריקה להתחלה"
        }
    }

    private func exportScan() {
        guard sessionManager.personPointCount > 0 else {
            alertMessage = "אין נקודות לייצוא. סרוק אדם קודם."
            showAlert = true
            return
        }

        isExporting = true

        DispatchQueue.global(qos: .userInitiated).async {
            let points = sessionManager.getPersonPoints()
            let exporter = FileExporter()

            var urls: [URL] = []

            if let objURL = exporter.exportToOBJ(points: points, filename: "person_scan") {
                urls.append(objURL)
            }
            if let plyURL = exporter.exportToPLY(points: points, filename: "person_scan") {
                urls.append(plyURL)
            }

            DispatchQueue.main.async {
                isExporting = false
                if urls.isEmpty {
                    alertMessage = "שגיאה בייצוא הקבצים"
                    showAlert = true
                } else {
                    exportedURLs = urls
                    showExportSheet = true
                }
            }
        }
    }
}

// MARK: - Share Sheet
struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: urls,
            applicationActivities: nil
        )
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
