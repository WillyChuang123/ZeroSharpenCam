import SwiftUI
import PhotosUI

/// 濾鏡清單管理：關閉的濾鏡不會出現在相機轉盤，檔案與設定都保留，隨時可以重新打開。
/// 也可以在這裡新增自訂濾鏡（單張提取 / 配對校準）。
struct LUTListManagerView: View {
    @ObservedObject var cam: CameraEngine
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(ZSCAppearance.storageKey) private var appearanceRaw: String = "dark"

    @State private var singlePickerItem: PhotosPickerItem? = nil
    @State private var showWizard = false

    private var effScheme: ColorScheme { ZSCAppearance.scheme(for: appearanceRaw) ?? colorScheme }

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
                addSection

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
            .scrollContentBackground(.hidden)
            .background(ZSCPalette.background(effScheme).ignoresSafeArea())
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
                        .foregroundColor(Color.zscAccent(effScheme))
                }
            }
            .sheet(isPresented: $showWizard) {
                StyleMatchWizardView(cam: cam, settings: settings)
            }
            .onValueChange(of: singlePickerItem) { newItem in
                guard let newItem else { return }
                let lang = settings.language
                Task { @MainActor in
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        cam.addCustomStyle(image, customName: nil, allowOverwriteOldest: true, lang: lang)
                    }
                    singlePickerItem = nil
                }
            }
        }
    }

    // MARK: - 新增濾鏡

    private var addSection: some View {
        Section {
            PhotosPicker(selection: $singlePickerItem, matching: .images) {
                HStack(spacing: 10) {
                    Image(systemName: "photo")
                        .frame(width: 22)
                        .foregroundColor(Color.zscAccent(effScheme))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(settings.tr("從單張相片提取風格", "Extract from One Photo"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.primary)
                        Text(settings.tr("快速估算色調與色偏，不保證與原濾鏡一致", "Quick estimate of tone & tint; not an exact copy"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
            }

            Button {
                showWizard = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "scope")
                        .frame(width: 22)
                        .foregroundColor(Color.zscAccent(effScheme))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(settings.tr("配對校準（精準匹配目標相機的濾鏡）", "Match a Target Camera's Filter"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.primary)
                        Text(settings.tr("用本相機的「原圖」與目標相機「套用濾鏡後」的同一場景計算", "Compares an original from this camera with the target camera's filtered shot of the same scene"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)
                }
            }
        } header: {
            Text(settings.tr(
                "新增濾鏡 · 自訂 \(cam.customStyleCount)/\(LUTManager.maxCustomStyleCount)",
                "Add Filter · Custom \(cam.customStyleCount)/\(LUTManager.maxCustomStyleCount)"
            ))
        }
    }
}