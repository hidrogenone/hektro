import AppKit
import SwiftUI

struct LauncherView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image("HektroMark").resizable().scaledToFit().frame(width: 40, height: 40).accessibilityHidden(true)
                Text("Hektro").font(.system(size: 34, weight: .bold)).foregroundStyle(Theme.textColor)
            }
            Text("Open a project folder. Its agents work side by side here.").foregroundStyle(Theme.textColor.opacity(0.6))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(model.store.recentProjects(), id: \.path) { project in
                    Button {
                        model.openProject(project.path)
                    } label: {
                        HStack {
                            Image(systemName: "folder")
                            Text((project.path as NSString).lastPathComponent).fontWeight(.semibold)
                            Text(project.path).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Theme.cardColor, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
            Button("Open folder…") { pickFolder() }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accentColor)
                .foregroundStyle(Theme.onAccentColor) // readable on every accent (Graphite's is light grey)
        }
        .frame(maxWidth: 560)
        .padding(40)
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Open"
        if panel.runModal() == .OK, let url = panel.url { model.openProject(url.path) }
    }
}
