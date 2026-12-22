import SwiftUI

private let ink = Color(red: 0.045, green: 0.065, blue: 0.12)
private let panel = Color(red: 0.085, green: 0.115, blue: 0.19)
private let mint = Color(red: 0.50, green: 0.94, blue: 0.82)
private let lilac = Color(red: 0.65, green: 0.64, blue: 0.98)

struct ContentView: View {
    @EnvironmentObject private var manager: NightManager
    @AppStorage("sensitivity") private var sensitivity = 0.5
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                TonightView(sensitivity: sensitivity)
            }
            .tabItem { Label("Сегодня", systemImage: "moon.stars") }.tag(0)

            NavigationStack {
                HistoryView()
            }
            .tabItem { Label("История", systemImage: "calendar") }.tag(1)

            NavigationStack {
                SettingsView(sensitivity: $sensitivity)
            }
            .tabItem { Label("Настройки", systemImage: "gearshape") }.tag(2)
        }
        .tint(mint)
        .alert("NightSound", isPresented: Binding(get: { manager.errorMessage != nil }, set: { if !$0 { manager.errorMessage = nil } })) {
            Button("OK") { manager.errorMessage = nil }
        } message: { Text(manager.errorMessage ?? "") }
    }
}

private struct Screen<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ZStack {
            ink.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    content
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(maxWidth: 650)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
    }
}

private struct Surface<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(panel, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.06)))
    }
}

private struct TonightView: View {
    @EnvironmentObject private var manager: NightManager
    let sensitivity: Double
    @State private var confirmingStop = false

    var body: some View {
        Screen {
            VStack(alignment: .leading, spacing: 6) {
                Text("NightSound").font(.system(size: 38, weight: .bold, design: .rounded))
                Text(nightDate(Date()).capitalized).foregroundStyle(.secondary)
            }
            VStack(spacing: 17) {
                HStack(spacing: 7) {
                    Circle().fill(manager.recording ? Color.red : mint).frame(width: 8, height: 8)
                    Text(manager.recording ? "ИДЁТ ЗАПИСЬ" : manager.analyzing ? "АНАЛИЗ ЗАПИСИ" : "ГОТОВО К ЗАПИСИ")
                        .font(.caption.weight(.semibold))
                        .tracking(1.6)
                        .foregroundStyle(manager.recording ? Color.red : mint)
                }
                ZStack {
                    Circle().stroke(lilac.opacity(0.09), lineWidth: 1).frame(width: 224, height: 224)
                    Circle().stroke(lilac.opacity(0.13), lineWidth: 1).frame(width: 192, height: 192)
                    Circle().fill(RadialGradient(colors: [lilac.opacity(0.22), panel], center: .center, startRadius: 5, endRadius: 88))
                        .frame(width: 160, height: 160)
                    if manager.recording {
                        Image(systemName: "mic.fill").font(.system(size: 58, weight: .light)).foregroundStyle(mint)
                    } else {
                        Image(systemName: "moon.stars.fill").font(.system(size: 62, weight: .light)).foregroundStyle(lilac)
                    }
                }
                Text(clockString(manager.elapsed))
                    .font(.system(size: 43, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                Waveform(levels: manager.levels, live: manager.recording)
                    .frame(height: 48)
                    .accessibilityLabel(manager.recording ? "Уровень звука" : "Запись не активна")
                Text(manager.recording
                     ? "Можно заблокировать экран.\nМикрофон продолжит запись."
                     : "Запишите ночь и послушайте интересующие звуковые эпизоды утром.")
                    .multilineTextAlignment(.center)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 24)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [panel, ink], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 28))
            .overlay(RoundedRectangle(cornerRadius: 28).stroke(lilac.opacity(0.12)))
            Button {
                if manager.recording { confirmingStop = true }
                else { Task { await manager.start(sensitivity: sensitivity) } }
            } label: {
                HStack(spacing: 11) {
                    if manager.starting || manager.analyzing {
                        ProgressView().tint(ink)
                    } else {
                        Image(systemName: manager.recording ? "stop.fill" : "mic.fill")
                    }
                    Text(manager.recording ? "Завершить запись" : manager.analyzing ? "Анализ, подождите…" : manager.starting ? "Подготовка…" : "Начать запись")
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .foregroundStyle(ink)
                .background(manager.recording ? Color.red.opacity(0.82) : mint, in: RoundedRectangle(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            .disabled(manager.starting || manager.analyzing)
            if let night = manager.latest {
                NavigationLink {
                    NightDetail(id: night.id)
                } label: {
                    Surface {
                        HStack {
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Последняя запись").font(.caption).foregroundStyle(.secondary)
                                Text(nightDate(night.date)).font(.headline)
                                Text("\(shortDuration(night.duration)) · \(night.analysis.title)")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(mint)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(manager.recording)
            } else {
                Label("Звук сохраняется на iPhone. Без аккаунта и облака.", systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !manager.recording {
                Text("Записывайте окружающих только с их согласия.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("Завершить ночную запись?", isPresented: $confirmingStop, titleVisibility: .visible) {
            Button("Завершить и проанализировать", role: .destructive) { manager.stop() }
            Button("Продолжить запись", role: .cancel) {}
        }
    }
}

private struct Waveform: View {
    let levels: [Double]
    let live: Bool
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 3) {
                ForEach(Array(levels.enumerated()), id: \.offset) { index, level in
                    Capsule()
                        .fill(live ? mint.opacity(0.4 + Double(index) / Double(levels.count) * 0.6) : lilac.opacity(0.33))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(4, geo.size.height * level))
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

private struct HistoryView: View {
    @EnvironmentObject private var manager: NightManager
    var body: some View {
        Screen {
            Text("Ваши ночи").font(.system(size: 34, weight: .bold, design: .rounded))
            if manager.nights.filter({ $0.analysis != .recording }).isEmpty {
                Surface {
                    Image(systemName: "moon.zzz").font(.largeTitle).foregroundStyle(lilac)
                    Text("Пока нет записей").font(.headline)
                    Text("Начните запись во вкладке «Сегодня».").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            ForEach(manager.nights.filter { $0.analysis != .recording }) { night in
                NavigationLink {
                    NightDetail(id: night.id)
                } label: {
                    Surface {
                        HStack(spacing: 14) {
                            Image(systemName: "waveform")
                                .font(.title2)
                                .foregroundStyle(lilac)
                                .frame(width: 48, height: 48)
                                .background(lilac.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 6) {
                                Text(nightDate(night.date)).font(.headline)
                                Text("\(shortDuration(night.duration)) · \(night.events.count) эп.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                Text(night.analysis.title).font(.caption).foregroundStyle(mint)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(manager.recording)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct NightDetail: View {
    @EnvironmentObject private var manager: NightManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = NightPlayer()
    @State private var confirmDelete = false
    let id: UUID
    private var night: NightRecord? { manager.nights.first(where: { $0.id == id }) }

    var body: some View {
        Screen {
            if let night {
                VStack(alignment: .leading, spacing: 5) {
                    Text(nightDate(night.date)).font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("Начало в \(eventTime(night.date, 0))").foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    Metric(title: "Записано", value: shortDuration(night.duration), icon: "clock")
                    Metric(title: "Эпизоды", value: night.analysis == .classified || night.analysis == .levelOnly ? "\(night.events.count)" : "—", icon: "waveform")
                }
                if let note = night.interruption {
                    Label(note, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                Surface {
                    Text("Ночная шкала").font(.headline)
                    EventTimeline(night: night).frame(height: 40)
                    HStack {
                        Text(eventTime(night.date, 0))
                        Spacer()
                        Text(eventTime(night.date, night.duration))
                    }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    if night.analysis == .classified || night.analysis == .levelOnly {
                        Text("Отмечено: \(shortDuration(night.eventDuration))")
                            .font(.subheadline).foregroundStyle(mint)
                    }
                }
                Surface {
                    Text("Вся запись").font(.headline)
                    HStack(spacing: 14) {
                        Button {
                            if player.playing { player.pause() }
                            else { player.play(from: player.position) }
                        } label: {
                            Image(systemName: player.playing ? "pause.fill" : "play.fill")
                                .font(.title3).foregroundStyle(ink)
                                .frame(width: 48, height: 48)
                                .background(mint, in: Circle())
                        }.buttonStyle(.plain).accessibilityLabel(player.playing ? "Пауза" : "Воспроизвести")
                            .disabled(player.duration <= 0)
                        VStack(spacing: 4) {
                            Slider(value: Binding(get: { min(player.position, max(1, player.duration)) },
                                                  set: { player.seek($0) }), in: 0...max(1, player.duration))
                                .disabled(player.duration <= 0)
                            HStack {
                                Text(clockString(player.position))
                                Spacer()
                                Text(clockString(player.duration))
                            }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    if let problem = player.error { Text(problem).font(.caption).foregroundStyle(.orange) }
                    if let url = try? NightFiles.audio(night), player.duration > 0 {
                        ShareLink(item: url) { Label("Поделиться аудиофайлом", systemImage: "square.and.arrow.up") }
                            .font(.subheadline)
                    }
                }
                Text(night.analysis.title).font(.title2.bold())
                if night.analysis == .processing {
                    ProgressView("Обработка аудио…").font(.subheadline)
                    Text("Для длинной записи анализ может занять время.").font(.caption).foregroundStyle(.secondary)
                } else if night.analysis == .pending || night.analysis == .unavailable {
                    Button("Проанализировать запись") { manager.analyze(id) }
                        .buttonStyle(.borderedProminent).tint(mint).foregroundStyle(ink)
                        .disabled(manager.analyzing || manager.recording)
                } else {
                    if night.events.isEmpty {
                        Text("По выбранной чувствительности эпизодов не обнаружено.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(night.events) { event in
                        Button {
                            player.play(from: max(0, event.start - 1), to: min(night.duration, event.end + 1))
                        } label: {
                            HStack(spacing: 13) {
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 30)).foregroundStyle(mint)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(eventTime(night.date, event.start)).font(.headline.monospacedDigit())
                                    Text(shortDuration(event.duration)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let c = event.confidence {
                                    Text("\(Int(c * 100))%").font(.caption.monospacedDigit()).foregroundStyle(lilac)
                                }
                            }.padding(14).background(panel, in: RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                        .disabled(player.duration <= 0)
                    }
                }
                Text(night.analysis == .levelOnly
                     ? "Отмечены звуки по громкости: речь, шум и другие звуки тоже могут попасть в список."
                     : "Метки возможного храпа являются приблизительными. Это не медицинская диагностика.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Удалить запись", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }.disabled(manager.recording || manager.analyzing)
            } else {
                Text("Запись не найдена").foregroundStyle(.secondary)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if let night { player.load(night) } }
        .onDisappear { player.pause(); player.stop() }
        .confirmationDialog("Удалить аудио и данные этой ночи?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                player.pause()
                player.stop()
                manager.delete(id)
                if manager.nights.first(where: { $0.id == id }) == nil { dismiss() }
            }
            Button("Отмена", role: .cancel) {}
        }
    }
}

private struct Metric: View {
    let title: String
    let value: String
    let icon: String
    var body: some View {
        Surface {
            Image(systemName: icon).foregroundStyle(lilac)
            Text(value).font(.title2.bold()).minimumScaleFactor(0.65).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct EventTimeline: View {
    let night: NightRecord
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8).fill(ink)
                if night.duration > 0 {
                    ForEach(night.events) { event in
                        let start = min(1, max(0, event.start / night.duration))
                        let width = min(1 - start, max(0, event.duration / night.duration))
                        Rectangle().fill(mint.opacity(0.80))
                            .frame(width: min(geo.size.width * (1 - start), max(1, geo.size.width * width)))
                            .offset(x: geo.size.width * start)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }.accessibilityLabel("Шкала обнаруженных звуковых эпизодов")
    }
}

private struct SettingsView: View {
    @EnvironmentObject private var manager: NightManager
    @Binding var sensitivity: Double
    var body: some View {
        Screen {
            Text("Настройки").font(.system(size: 34, weight: .bold, design: .rounded))
            Surface {
                Label("Чувствительность", systemImage: "waveform.path").font(.headline)
                Slider(value: $sensitivity, in: 0...1).disabled(manager.recording)
                HStack {
                    Text("Низкая")
                    Spacer()
                    Text("Высокая")
                }.font(.caption).foregroundStyle(.secondary)
                Text("Влияет на обнаружение эпизодов будущих записей. Чем выше, тем больше тихих звуков может попасть в отчёт.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Surface {
                Label("Память iPhone", systemImage: "internaldrive").font(.headline)
                Text(ByteCountFormatter.string(fromByteCount: manager.usedBytes, countStyle: .file))
                    .font(.title2.bold())
                Text("Аудиозаписи хранятся на устройстве. Удалите отдельную ночь в истории, чтобы освободить память.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Surface {
                Label("Конфиденциальность", systemImage: "lock.shield").font(.headline)
                Text("Микрофон включается только после запуска записи. Нет отправки аудио в интернет и рекламных трекеров. Запись видима в интерфейсе и индикаторе микрофона iOS.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Surface {
                Label("О приложении", systemImage: "info.circle").font(.headline)
                Text("NightSound · 1.0")
                Text("Анализ использует системную модель распознавания звуков, если она поддерживает храп. Иначе приложение отмечает заметные звуки. Оно не определяет апноэ и не оценивает здоровье.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}
