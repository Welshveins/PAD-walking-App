import SwiftUI
import Charts
import CoreMotion

// MARK: - MODEL
struct WalkEntry: Identifiable, Codable {
    let id: UUID
    let date: Date
    let duration: Int      // seconds
    let onsetTime: Int     // seconds
    let painCategory: PainCategory
    let steps: Int         // steps recorded for this walk
}

enum PainCategory: String, Codable, CaseIterable {
    case none, mild, moderate, severe

    var color: Color {
        switch self {
        case .none: return .blue
        case .mild: return .yellow
        case .moderate: return .orange
        case .severe: return .red
        }
    }

    var label: String {
        switch self {
        case .none: return "No Pain"
        case .mild: return "Mild"
        case .moderate: return "Moderate"
        case .severe: return "Severe"
        }
    }
}

// MARK: - VIEWMODEL (with CMPedometer)
class PADViewModel: ObservableObject {
    // patient
    @Published var name = ""
    @Published var dob: Date = Calendar.current.date(byAdding: .year, value: -60, to: Date())!

    // walk state
    @Published var walking = false
    @Published var counter = 0
    @Published var onsetTime: Int? = nil
    @Published var showOnsetButton = false

    // steps
    @Published var steps: Int = 0              // live step count for current walk

    // data
    @Published var entries: [WalkEntry] = []
    @Published var feedbackMessage = ""
    @Published var showResults = false

    // pedometer
    private var pedometer: CMPedometer?
    private var pedometerStartDate: Date?

    init() { loadEntries() }

    var age: Int { Calendar.current.dateComponents([.year], from: dob, to: Date()).year ?? 0 }

    var lastThreeAverage: Int {
        let last3 = entries.suffix(3).map { $0.duration }
        guard !last3.isEmpty else { return 0 }
        return last3.reduce(0, +) / last3.count
    }

    // --- Walk control ---
    func startWalk() {
        // reset state
        counter = 0
        onsetTime = nil
        showOnsetButton = true
        steps = 0

        walking = true

        // start pedometer for foreground counting
        startPedometer()
    }

    func markOnset() {
        onsetTime = counter
        showOnsetButton = false
        // light haptic
        let g = UIImpactFeedbackGenerator(style: .medium)
        g.impactOccurred()
    }

    func stopWalk() {
        walking = false
        // stop pedometer updates (we will keep pedometer until saved to prevent missing partial data)
        stopPedometer()
    }

    func saveWalk(category: PainCategory) {
        // Make sure we record the steps captured so far
        let entry = WalkEntry(
            id: UUID(),
            date: Date(),
            duration: counter,
            onsetTime: onsetTime ?? 0,
            painCategory: category,
            steps: steps
        )

        entries.append(entry)
        saveEntries()

        if let last = entries.dropLast().last {
            feedbackMessage = counter > last.duration ?
                "🌟 Well done! That's an improvement!" :
                "👍 Keep going — you'll improve over time!"
        } else {
            feedbackMessage = "Great start — keep going!"
        }

        // stop and clear pedometer
        stopPedometer()
        steps = 0

        // reset walk state
        counter = 0
        onsetTime = nil
        walking = false
        showOnsetButton = false

        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            self.feedbackMessage = ""
        }
    }

    // MARK: - Pedometer (foreground-only)
    private func startPedometer() {
        guard CMPedometer.isStepCountingAvailable() else {
            // device doesn't support pedometer (or running in simulator)
            return
        }

        pedometer = CMPedometer()
        let from = Date()
        pedometerStartDate = from

        pedometer?.startUpdates(from: from, withHandler: { [weak self] data, error in
            guard let self = self else { return }
            DispatchQueue.main.async {
                if let err = error {
                    // optionally handle error
                    print("Pedometer error: \(err.localizedDescription)")
                } else if let data = data {
                    // numberOfSteps is cumulative since `from` date
                    self.steps = data.numberOfSteps.intValue
                }
            }
        })
    }

    private func stopPedometer() {
        pedometer?.stopUpdates()
        pedometer = nil
        pedometerStartDate = nil
    }

    // MARK: - Persistence
    func saveEntries() {
        if let encoded = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(encoded, forKey: "PAD_ENTRIES")
        }
    }

    func loadEntries() {
        if let data = UserDefaults.standard.data(forKey: "PAD_ENTRIES"),
           let decoded = try? JSONDecoder().decode([WalkEntry].self, from: data) {
            entries = decoded
        }
    }

    func resetAllData() {
        entries.removeAll()
        UserDefaults.standard.removeObject(forKey: "PAD_ENTRIES")
    }

    // MARK: - Weekly averages (include avg steps)
    struct WeeklyStats: Identifiable {
        var id = UUID()
        let weekStart: Date
        let count: Int
        let avgOnset: Double
        let avgDuration: Double
        let avgSteps: Double
    }

    func weeklyAverages() -> [WeeklyStats] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: entries) { entry -> Date in
            let comp = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: entry.date)
            return calendar.date(from: comp)!
        }

        return grouped.map { (weekStart, items) in
            WeeklyStats(
                weekStart: weekStart,
                count: items.count,
                avgOnset: Double(items.map { $0.onsetTime }.reduce(0, +)) / Double(items.count),
                avgDuration: Double(items.map { $0.duration }.reduce(0, +)) / Double(items.count),
                avgSteps: Double(items.map { $0.steps }.reduce(0, +)) / Double(items.count)
            )
        }
        .sorted { $0.weekStart < $1.weekStart }
    }
}

// MARK: - APP ENTRY
@main
struct PADWalkingApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

// MARK: - MAIN VIEW
struct ContentView: View {
    @StateObject var vm = PADViewModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                // Patient info
                VStack(spacing: 8) {
                    TextField("Enter your name", text: $vm.name)
                        .textFieldStyle(.roundedBorder)
                        .padding(.horizontal)
                    DatePicker("Date of Birth", selection: $vm.dob, displayedComponents: .date)
                        .padding(.horizontal)
                    Text("Age: \(vm.age)").font(.headline)
                }
                .padding()
                .background(Color.gray.opacity(0.2))
                .cornerRadius(12)

                // Timer (large)
                Text("\(vm.counter) s")
                    .font(.system(size: 56, weight: .bold))
                    .padding(.top, 4)

                if vm.walking && vm.counter > vm.lastThreeAverage && vm.lastThreeAverage > 0 {
                    Text("⭐️⭐️⭐️")
                        .font(.system(size: 80))
                        .padding(.bottom, 3)
                }

                // Onset Button/Users/chrisdavies/Desktop/claudication_form_functional.html..txt
                if vm.walking && vm.showOnsetButton {
                    Button("Pain Starts") { vm.markOnset() }
                        .font(.title2.bold())
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background(Color(red:0.75, green:0.0, blue:0.65))
                        .foregroundColor(.white)
                        .cornerRadius(20)
                        .padding(.horizontal)
                }

                // Start / Stop
                Button(action: {
                    vm.walking ? vm.stopWalk() : vm.startWalk()
                }) {
                    Text(vm.walking ? "STOP" : "START WALK")
                        .font(.largeTitle.bold())
                        .frame(maxWidth: .infinity, minHeight: 120)
                        .background(vm.walking ? Color.red : Color.green)
                        .foregroundColor(.white)
                        .cornerRadius(30)
                }
                .padding(.horizontal)

                // Steps display (smaller than timer)
                Text("Steps: \(vm.steps)")
                    .font(.title3)          // smaller than timer
                    .foregroundColor(.secondary)
                    .padding(.top, 10)

                // Pain buttons after stopping
                if !vm.walking && vm.counter > 0 {
                    Text("Final Pain Level")
                        .font(.title3.bold())

                    HStack(spacing: 6) {
                        painButton("No Pain", cat: .none, color: .blue)
                        painButton("Mild", cat: .mild, color: .yellow)
                        painButton("Moderate", cat: .moderate, color: .orange)
                        painButton("Severe", cat: .severe, color: .red)
                    }
                    .padding(.horizontal)
                }

                // Feedback message
                if !vm.feedbackMessage.isEmpty {
                    Text(vm.feedbackMessage)
                        .font(.headline)
                        .padding(.top, 8)
                        .multilineTextAlignment(.center)
                }

                Spacer()

                // subtle Results button (lighter grey)
                NavigationLink("Results") { ResultsView(vm: vm) }
                    .font(.headline)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color(white:0.75))
                    .foregroundColor(Color.black.opacity(0.55))
                    .cornerRadius(12)
                    .padding(.horizontal)
            }
            .padding(.top, 4)
            .navigationTitle("PAD Walking App")
        }
        // Timer increment runs always (works while view exists)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            if vm.walking {
                vm.counter += 1
            }
        }
    }

    func painButton(_ text: String, cat: PainCategory, color: Color) -> some View {
        Button(action: {
            vm.saveWalk(category: cat)
        }) {
            Text(text)
                .font(.caption.weight(.bold))
                .frame(width: 60, height: 50)
                .background(color)
                .foregroundColor(.white)
                .cornerRadius(10)
        }
    }
}

// MARK: - RESULTS VIEW (with password-protected delete)
struct ResultsView: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var vm: PADViewModel

    @State private var showPasswordPrompt = false
    @State private var passwordInput = ""
    @State private var wrongPassword = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Button("⬅️ Back to Record Page") { dismiss() }
                    .font(.title2)

                NavigationLink("📈 View Graph") { GraphView(vm: vm) }
                    .buttonStyle(.borderedProminent).font(.title2)
                NavigationLink("📊 Weekly Averages") { WeeklyAveragesView(vm: vm) }
                    .buttonStyle(.borderedProminent).font(.title2)
                NavigationLink("📋 View Progress Log") { LogView(vm: vm) }
                    .buttonStyle(.borderedProminent).font(.title2)

                // Delete All Results (password required)
                Button(role: .destructive) {
                    showPasswordPrompt = true
                } label: {
                    Text("Delete All Results")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.red.opacity(0.75))
                        .foregroundColor(.white)
                        .cornerRadius(12)
                        .padding(.top, 20)
                }

                Spacer()
            }
            .padding()
            .navigationTitle("Results")
            .alert("Enter Password", isPresented: $showPasswordPrompt) {
                TextField("Password", text: $passwordInput)
                Button("Cancel", role: .cancel) { passwordInput = "" }
                Button("Delete", role: .destructive) {
                    if passwordInput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "claudication" {
                        vm.resetAllData()
                    } else {
                        wrongPassword = true
                    }
                    passwordInput = ""
                }
            } message: {
                Text("Enter the password to delete all results.")
            }
            .alert("Incorrect Password", isPresented: $wrongPassword) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("The password you entered is incorrect.")
            }
        }
    }
}

// MARK: - WEEKLY AVERAGES VIEW (includes avg steps)
struct WeeklyAveragesView: View {
    @ObservedObject var vm: PADViewModel

    func formatTime(_ seconds: Double) -> String {
        let s = Int(round(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    var body: some View {
        List {
            ForEach(vm.weeklyAverages()) { w in
                HStack {
                    VStack(alignment: .leading) {
                        Text(w.weekStart.formatted(date: .abbreviated, time: .omitted)).font(.headline)
                        Text("Entries: \(w.count)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text("Avg Onset: \(formatTime(w.avgOnset))")
                        Text("Avg Max: \(formatTime(w.avgDuration))")
                        Text("Avg Steps: \(Int(round(w.avgSteps))) steps")
                    }
                    .font(.subheadline)
                }
                .padding(.vertical, 6)
            }
        }
        .navigationTitle("Weekly Averages")
    }
}

// MARK: - PROGRESS LOG
struct LogView: View {
    @ObservedObject var vm: PADViewModel

    var body: some View {
        List(vm.entries.sorted { $0.date > $1.date }) { e in
            VStack(alignment: .leading, spacing: 6) {
                Text(e.date.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                HStack {
                    Text("Onset: \(e.onsetTime) s")
                    Spacer()
                    Text("Max: \(e.duration) s")
                    Spacer()
                    Text("Steps: \(e.steps)")
                }
                Text("Pain: \(e.painCategory.label)").font(.subheadline).foregroundColor(.secondary)
            }
            .padding(.vertical, 6)
        }
        .navigationTitle("Progress Log")
    }
}

// MARK: - GRAPH VIEW (points only, chronological)
struct GraphView: View {
    @ObservedObject var vm: PADViewModel

    var body: some View {
        VStack {
            if vm.entries.isEmpty {
                Text("No walks yet").foregroundColor(.gray)
            } else {
                let sorted = vm.entries.sorted { $0.date < $1.date } // chronological: oldest -> newest
                Chart {
                    // Max walking points (color-coded by pain)
                    ForEach(sorted) { e in
                        PointMark(x: .value("Date", e.date), y: .value("Max Walk", e.duration))
                            .foregroundStyle(e.painCategory.color)
                            .symbolSize(200)
                    }

                    // Onset points (purple)
                    ForEach(sorted) { e in
                        PointMark(x: .value("Date", e.date), y: .value("Onset", e.onsetTime))
                            .foregroundStyle(.purple)
                            .symbolSize(150)
                    }
                }
                .padding()
                .frame(height: 350)
            }
        }
        .navigationTitle("Progress Graph")
    }
}
