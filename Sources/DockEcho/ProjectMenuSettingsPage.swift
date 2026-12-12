import SwiftUI

/// Place below the existing quantity editor. The host supplies scrolling, margins and the defaults domain.
struct ProjectMenuSettingsPage: View {
    @AppStorage(ProjectMenuPreference.pinningKey) private var pinning = ProjectMenuPreference.pinningDefault

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            VStack(alignment: .leading, spacing: SettingsWindowLayout.iconGap) {
                SettingsGroup(ProjectMenuSettingsText.recent) {
                    ForEach(ProjectMenuPreference.recentOptions) { option in
                        if option.id != ProjectMenuPreference.recentOptions.first?.id { Divider() }
                        ProjectRecentToggle(option)
                    }
                }
                Text(ProjectMenuSettingsText.limitHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingsGroup(ProjectMenuSettingsText.pins) {
                SettingsToggle(ProjectMenuSettingsText.pinTitle, detail: ProjectMenuSettingsText.pinDetail,
                               isOn: $pinning)
            }
        }
    }
}

private struct ProjectRecentToggle: View {
    let option: ProjectMenuPreference.RecentOption
    @AppStorage private var isOn: Bool

    init(_ option: ProjectMenuPreference.RecentOption) {
        self.option = option
        _isOn = AppStorage(wrappedValue: ProjectMenuPreference.recentDefault(for: option.id),
                           ProjectMenuPreference.recentPrefix + option.id)
    }

    var body: some View {
        SettingsToggle(option.title, detail: option.detail, isOn: $isOn)
    }
}
