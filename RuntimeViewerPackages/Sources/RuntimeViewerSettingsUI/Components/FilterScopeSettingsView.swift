#if os(macOS)

import SwiftUI
import RuntimeViewerCore
import RuntimeViewerSettings
import UIFoundationSettingsUI

/// Settings › Filter Scope (proposal `filter-scope-global`): the global scope every image's object
/// list is filtered by, and the images that override some of it.
///
/// An override is made and changed from the scope popover of the image's own list in a document
/// window's sidebar, the one place that knows which image is meant; this page lists what the
/// overrides hold and puts an item, or a whole image, back on the global scope.
///
/// On the Mac only: the object lists of the iOS family have no scope button, so a list there would
/// be filtered with nothing on screen to say so.
struct FilterScopeSettingsView: View {
    @AppSettings(\.filterScope)
    var settings

    var body: some View {
        SettingsForm {
            Section {
                ForEach(RuntimeObjectScope.KindGroup.allCases, id: \.self) { group in
                    KindGroupRow(group: group, scope: $settings.global)
                }
            } header: {
                Text("Kind")
            } footer: {
                Text("Objects of an unchecked kind are left out of the sidebar's object lists.")
            }

            Section {
                ForEach(RuntimeObjectScope.Property.allCases, id: \.self) { property in
                    Picker(property.title, selection: $settings.global[property]) {
                        ForEach([RuntimeObjectScope.PropertyState.any, .only, .exclude], id: \.self) { state in
                            Text(state.title).tag(state)
                        }
                    }
                    .pickerStyle(.segmented)
                    .help(property.explanation)
                }
            } header: {
                Text("Properties")
            } footer: {
                Text("The scope applies to every image. An image can override some of it; its other items keep following this one.")
            }

            ImageOverridesSection(settings: $settings)
        }
    }
}

/// A language group: a checkbox for all of its kinds, mixed while only some are listed, and below it
/// one for each kind, in columns under the group's title.
private struct KindGroupRow: View {
    let group: RuntimeObjectScope.KindGroup

    @Binding
    var scope: RuntimeObjectScope

    /// From the disclosure group's leading edge to its title, past the chevron and the checkbox.
    private static let titleInset: CGFloat = 32

    /// Between a checkbox and its title, as the system sets it.
    private static let titleSpacing: CGFloat = 6

    var body: some View {
        RowDisclosureGroup {
            HStack(alignment: .top, spacing: 0) {
                ForEach(KindColumn.allCases, id: \.self) { column in
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(column.kinds(of: group), id: \.self) { kind in
                            Toggle(kind.scopeTitle, isOn: isIncluded(kind))
                        }
                    }
                    .frame(width: column.width, alignment: .leading)
                }
            }
            // A disclosure group centres content narrower than its row.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Self.titleInset)
            .padding(.top, 2)
        } label: {
            HStack(spacing: Self.titleSpacing) {
                Toggle(group.title, sources: group.kinds.map(isIncluded), isOn: \.self)
                    .labelsHidden()
                // Not the checkbox's own title, which would take the click that opens the row.
                Text(group.title)
                    .accessibilityHidden(true)
            }
        }
        .toggleStyle(.checkbox)
    }

    private func isIncluded(_ kind: RuntimeObjectKind) -> Binding<Bool> {
        Binding(
            get: { scope.includes(kind) },
            set: { isIncluded in
                guard isIncluded != scope.includes(kind) else { return }
                scope.toggleKind(kind)
            }
        )
    }
}

/// A column of a group's checkboxes. The widths are fixed, as the settings window's is, so that the
/// columns of all groups line up.
private enum KindColumn: CaseIterable {
    case first
    case second
    case third

    /// Room for the column's widest title; the last column takes what it needs.
    var width: CGFloat? {
        switch self {
        case .first: 96
        case .second: 160
        case .third: nil
        }
    }

    func kinds(of group: RuntimeObjectScope.KindGroup) -> [RuntimeObjectKind] {
        group.kinds.enumerated().filter { position, kind in
            Self.column(of: kind, at: position) == self
        }.map(\.element)
    }

    /// Swift's types, their extensions and their conformances have a column each, so a row is about
    /// one kind of type; another group's kinds fill one row after the other.
    private static func column(of kind: RuntimeObjectKind, at position: Int) -> KindColumn {
        switch kind {
        case .swift(.type): .first
        case .swift(.extension): .second
        case .swift(.conformance): .third
        case .c, .cPlusPlus, .objc: allCases[position % allCases.count]
        }
    }
}

/// The images that override some of the global scope, each with what it overrides.
private struct ImageOverridesSection: View {
    @Binding
    var settings: RuntimeViewerSettings.Settings.FilterScopeSettings

    /// By engine, then by image, so one engine's images stay together.
    private var sortedOverrides: [RuntimeViewerSettings.Settings.ImageFilterScopeOverride] {
        settings.imageOverrides.sorted { first, second in
            if first.engine.name != second.engine.name {
                return first.engine.name.localizedStandardCompare(second.engine.name) == .orderedAscending
            }
            return first.imageName.localizedStandardCompare(second.imageName) == .orderedAscending
        }
    }

    var body: some View {
        Section {
            if settings.imageOverrides.isEmpty {
                Text("No image overrides the global scope.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sortedOverrides) { override in
                    RowDisclosureGroup {
                        ForEach(override.entries, id: \.self) { entry in
                            HStack {
                                Text(entry.title)
                                Spacer()
                                Text(entry.displayValue)
                                    .foregroundStyle(.secondary)
                                Button {
                                    settings.revert(entry.items, forImageAt: override.imagePath, engineKey: override.engine.key)
                                } label: {
                                    Image(systemName: "arrow.uturn.backward")
                                }
                                .buttonStyle(.borderless)
                                .help("Use the global value")
                            }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(override.imageName)
                                Text(override.engine.name.isEmpty ? override.engine.key : override.engine.name)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .help(override.imagePath)
                            Spacer()
                            Text(override.entries.count == 1 ? "1 override" : "\(override.entries.count) overrides")
                                .foregroundStyle(.secondary)
                            Button("Remove") {
                                settings.removeOverride(forImageAt: override.imagePath, engineKey: override.engine.key)
                            }
                            .help("Put every item of this image back on the global scope")
                        }
                    }
                }
            }
        } header: {
            Text("Image Overrides")
        } footer: {
            Text("Set an image's own scope from the Filter Scope button below its object list in the sidebar. Items it does not override follow the global scope.")
        }
    }
}

#endif
