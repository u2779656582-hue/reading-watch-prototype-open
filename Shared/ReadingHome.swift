import SwiftUI

struct ReadingHome: View {
    @Bindable var store: ReadingStore
    @Environment(\.scenePhase) private var phase
    @State private var nextStep = ""
    @State private var exportURL: URL?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if let reading = store.current { activeSession(reading) }
                    else { setup }
                    if let problem = store.status {
                        Text(problem).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 480)
                .padding()
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(store.smoke ? "安装测试" : "接着读")
            .tint(.teal)
            .sheet(item: $store.selectedProbe) { probe in CheckIn(store: store, probe: probe) }
        }
        .task(id: phase) { await store.activateScene(phase == .active) }
        #if HEALTH_STUDY
        .task(id: phase == .active ? store.current?.resumedAt : nil) {
            if phase == .active { await store.pollHealth() }
        }
        #endif
        .task(id: store.current?.deadline) {
            guard let deadline = store.current?.deadline else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                await store.checkDeadline()
            } catch { }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("下一步做什么？").font(.headline)
            TextField("例如，读完第三节", text: $nextStep)
            let step = nextStep.trimmingCharacters(in: .whitespacesAndNewlines)
            Button(store.smoke ? "开始 90 秒测试" : "开始 25 分钟") {
                Task { await store.start(step.isEmpty ? "验证提醒并记录反馈" : step) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isStarting || (!store.smoke && step.isEmpty))

            if store.smoke {
                Text("开始约 12 秒后会有一次提醒。记录反馈并结束后，另一台设备就能接收记录。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                NavigationLink("研究采集") { ResearchSettings(store: store) }
            }
            NavigationLink("会话记录") { history }
            Label(store.paired ? "配套 App 已连接" : "等待配套 App", systemImage: store.paired ? "link" : "link.badge.plus")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func activeSession(_ reading: ReadingSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let step = store.recoveryStep {
                VStack(alignment: .leading, spacing: 4) {
                    Text("接着做").font(.caption).foregroundStyle(Color.teal)
                    Text(step).font(.headline)
                }
                .accessibilityElement(children: .combine)
            } else {
                Text(reading.nextStep).font(.headline)
            }

            TimelineView(.periodic(from: .now, by: 1)) { context in
                let elapsed = reading.elapsed(at: context.date)
                let left = max(0, Int(ceil(Double(reading.lengthSeconds) - elapsed)))
                VStack(alignment: .leading, spacing: 8) {
                    #if os(watchOS)
                    ZStack {
                        Circle().stroke(Color.teal.opacity(0.20), lineWidth: 3)
                        Circle().trim(from: 0, to: elapsed / Double(reading.lengthSeconds))
                            .stroke(Color.teal, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(String(format: "%02d:%02d", left / 60, left % 60))
                            .font(.system(.title3, design: .monospaced).weight(.semibold))
                    }
                    .frame(width: 92, height: 92)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("剩余 \(left / 60) 分 \(left % 60) 秒")
                    #else
                    ProgressView(value: elapsed, total: Double(reading.lengthSeconds))
                        .accessibilityLabel("会话进度")
                    Text(String(format: "%02d:%02d", left / 60, left % 60))
                        .font(.system(.title2, design: .monospaced).weight(.semibold))
                        .accessibilityLabel("剩余 \(left / 60) 分 \(left % 60) 秒")
                    #endif
                    if let probe = store.latestProbe(now: context.date), reading.resumedAt != nil {
                        Button("回答刚才的提醒") { store.selectedProbe = probe }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            if !store.notificationsAllowed {
                Text("通知权限未开启。计时仍可使用，可在系统设置开启提醒。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button(reading.resumedAt == nil ? "继续" : "暂停") { Task { await store.togglePause() } }
                .buttonStyle(.bordered)
                .disabled(store.isFinishing)
            Button("结束会话") { Task { await store.finish() } }
                .disabled(store.isFinishing)
            if store.isFinishing { ProgressView() }
        }
    }

    private var history: some View {
        List {
            if store.archive.history.isEmpty { Text("还没有完成的会话。") }
            ForEach(store.archive.history) { record in
                VStack(alignment: .leading, spacing: 5) {
                    Text(record.nextStep).font(.headline)
                    Text(record.device == .watch ? "Apple Watch" : "iPhone").font(.caption)
                    if record.smoke {
                        Text(record.probes.contains { $0.deliveredAt != nil } ? "已记录提醒" : "暂无已送达提醒")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    let answers = record.probes.compactMap(\.answer)
                    Text("\(answers.count) 次回答 · \(answers.filter { $0 == .wandered }.count) 次自报走神")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            #if os(iOS)
            if store.archive.history.contains(where: { !$0.smoke }) {
                Button("准备 JSON 导出") { exportURL = store.export() }
                if let exportURL { ShareLink(item: exportURL) { Label("分享或保存 JSON", systemImage: "square.and.arrow.up") } }
            }
            #endif
        }
        .navigationTitle("会话记录")
    }
}

private struct ResearchSettings: View {
    @Bindable var store: ReadingStore

    var body: some View {
        Form {
            Section {
                #if os(watchOS)
                Toggle("记录腕部动作摘要", isOn: $store.motionEnabled)
                #endif
                #if HEALTH_STUDY
                Toggle("读取心率和 HRV", isOn: Binding(get: { store.healthEnabled }, set: { enabled in
                    if enabled { Task { await store.enableHealth() } }
                    else { store.healthEnabled = false }
                }))
                #else
                Text("此构建可验证提醒流程。读取心率需要单独安装健康权限测试版。")
                    .font(.footnote).foregroundStyle(.secondary)
                #endif
            } footer: {
                Text("采集只用于研究，提醒仍按随机时间发送。记录保存在设备和已配对的 App 内。")
            }
        }
        .navigationTitle("研究采集")
    }
}

private struct CheckIn: View {
    let store: ReadingStore
    let probe: Probe
    @State private var interruption: Bool?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("震动前，你的注意力在哪里？").font(.headline)
                Picker("提醒打断了我", selection: $interruption) {
                    Text("未填写").tag(Optional<Bool>.none)
                    Text("是").tag(Optional(true))
                    Text("否").tag(Optional(false))
                }
                ForEach(Attention.allCases) { value in
                    Button(value.title) { store.answer(probe, as: value, unhelpful: interruption) }
                        .buttonStyle(.bordered)
                }
                Button("跳过") { dismiss() }
            }
            .padding()
        }
    }
}
