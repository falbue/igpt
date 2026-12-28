import ActivityKit
import SwiftUI
import WidgetKit

private struct Entry: TimelineEntry {
    let date = Date()
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry() }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry()], policy: .never))
    }
}

private struct TileBackground: ViewModifier {
    let tint: Color
    func body(content: Content) -> some View {
        let gradient = LinearGradient(colors: [tint, Color.black.opacity(0.1)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
        let surface = gradient.background(Color(red: 0.045, green: 0.083, blue: 0.16))
        if #available(iOS 17.0, *) {
            content.containerBackground(for: .widget) { surface }
        } else {
            content.padding(15).background(surface)
        }
    }
}

private struct ComposeView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if family == .accessoryCircular {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "square.and.pencil").font(.title2)
            }.widgetURL(ChatRoute.new.url).accessibilityLabel("Новый чат")
        } else {
            VStack(alignment: .leading) {
                HStack {
                    Image(systemName: "square.and.pencil").font(.title)
                    Spacer()
                    Text("igpt").font(.headline).opacity(0.8)
                }
                Spacer()
                Text("Новый чат").font(.title3.bold()).minimumScaleFactor(0.7)
            }
            .foregroundColor(.white)
            .modifier(TileBackground(tint: Color(red: 0, green: 0.53, blue: 0.54)))
            .widgetURL(ChatRoute.new.url)
        }
    }
}

private struct Panel: View {
    let roles: Bool
    private func action(_ route: ChatRoute, _ image: String, _ label: String) -> some View {
        Link(destination: route.url) {
            VStack(spacing: 8) {
                Image(systemName: image).font(.title2)
                Text(LocalizedStringKey(label)).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 16))
        }
    }
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(LocalizedStringKey(roles ? "Выбрать роль" : "Быстрые действия")).font(.headline)
                Spacer()
                Text("igpt").font(.subheadline.bold()).opacity(0.7)
            }
            HStack(spacing: 8) {
                if roles {
                    action(.programmer, "chevron.left.forwardslash.chevron.right", "Код")
                    action(.translator, "globe", "Перевод")
                    action(.teacher, "graduationcap", "Учёба")
                } else {
                    action(.new, "square.and.pencil", "Новый чат")
                    action(.scan, "text.viewfinder", "Текст с фото")
                    action(.temporary, "clock", "Временный")
                }
            }
        }
        .foregroundColor(.white)
        .modifier(TileBackground(tint: roles ? .indigo : Color(red: 0.05, green: 0.34, blue: 0.58)))
    }
}

private struct Compose: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "igpt.compose", provider: Provider()) { _ in ComposeView() }
            .configurationDisplayName("Новый чат")
            .description("Начните разговор одним касанием.")
            .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

private struct Shortcuts: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "igpt.actions", provider: Provider()) { _ in Panel(roles: false) }
            .configurationDisplayName("Быстрые действия")
            .description("Новый чат, текст с фото и временный чат.")
            .supportedFamilies([.systemMedium])
    }
}

private struct Roles: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "igpt.roles", provider: Provider()) { _ in Panel(roles: true) }
            .configurationDisplayName("Роли")
            .description("Откройте чат с программистом, переводчиком или преподавателем.")
            .supportedFamilies([.systemMedium])
    }
}

@main
struct IGPTWidgets: WidgetBundle {
    var body: some Widget {
        Compose()
        Shortcuts()
        Roles()
        if #available(iOS 16.1, *) { GenerationWidget() }
    }
}

@available(iOS 16.1, *)
private struct GenerationWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GenerationActivity.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "bubble.left.and.text.bubble.right.fill").foregroundColor(.teal)
                Text("igpt · Генерация ответа").font(.headline)
                Spacer()
                Text(context.state.started, style: .timer).monospacedDigit().frame(width: 72)
            }.padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text("igpt") }
                DynamicIslandExpandedRegion(.trailing) { Text(context.state.started, style: .timer).monospacedDigit() }
                DynamicIslandExpandedRegion(.bottom) { Text("Генерация ответа") }
            } compactLeading: {
                Image(systemName: "bubble.left.fill")
            } compactTrailing: {
                Text(context.state.started, style: .timer).monospacedDigit().frame(width: 48)
            } minimal: {
                Image(systemName: "bubble.left.fill")
            }
        }
    }
}
