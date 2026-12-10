import SwiftUI

/// 濾鏡清單管理：關閉的濾鏡不會出現在相機轉盤，檔案與設定都保留，隨時可以重新打開。
struct LUTListManagerView: View {
    @ObservedObject var cam: CameraEngine
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(ZSCAppearance.storageKey) private var appearanceRaw: String = "dark"

    private struct LUTGroup: Identifiable {
        let id: String
        let title: String
        let items: [LUTItem]
    }

    private var groups: [LUTGroup] {
        let all = cam.availableLUTs
        func pick(_ kind: LUTSourceKind) -> [LUTItem] { all.filter { $0.sourceKind == kind } }
        let result: [LUTGroup] = [
            LUTGroup(id: "builtIn", title: settings.tr("內建底片", "Built-in Film"), items: pick(.builtIn)),
            LUTGroup(id: "system", title: settings.tr("系統濾鏡", "System Filters"), items: pick(.systemFilter)),
            LUTGroup(id: "cube", title: settings.tr("匯入的 .cube", "Imported .cube"), items: pick(.cubeFile)),
            LUTGroup(id: "custom", title: settings.tr("自訂風格", "Custom Styles"), items: pick(.customStyle))
        ]
        return result.filter { !$0.items.isEmpty }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.items) { item in
                            Toggle(isOn: Binding(
                                get: { !cam.hiddenLUTIDs.contains(item.id) },
                                set: { cam.setLUTHidden(item, hidden: !$0) }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                                    if let subtitle = item.subtitle, !subtitle.isEmpty {
                                        Text(subtitle)
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    } header: {
                        HStack {
                            let shown = group.items.filter { !cam.hiddenLUTIDs.contains($0.id) }.count
                            Text("\(group.title) · \(shown)/\(group.items.count)")
                            Spacer()
                            let allShown = shown == group.items.count
                            Button(allShown ? settings.tr("全部隱藏", "Hide All") : settings.tr("全部顯示", "Show All")) {
                                cam.setLUTsHidden(group.items, hidden: allShown)
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .textCase(nil)
                        }
                    }
                }
            } 
            .navigationTitle(settings.tr("濾鏡清單", "Filter List"))
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                Text(settings.tr(
                    "關閉的濾鏡只是不顯示在相機轉盤，不會被刪除；原圖永遠保留。",
                    "Hidden filters are only removed from the camera dial, not deleted. OFF is always available."
                ))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(settings.tr("全部顯示", "Show All")) {
                        cam.showAllLUTs()
                    }
                    .disabled(cam.hiddenLUTIDs.isEmpty)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(settings.tr("完成", "Done")) { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundColor(Color.zscAccent(ZSCAppearance.scheme(for: appearanceRaw) ?? colorScheme))
                }
            }
        }
        .preferredColorScheme(ZSCAppearance.scheme(for: appearanceRaw))
    }
}