import SwiftUI

struct TrackTagView: View {
    let track: Track

    @ObservedObject private var tagStore = TagStore.shared
    @ObservedObject private var tagDefs  = TagDefinitions.shared
    @ObservedObject private var library  = MusicLibrary.shared

    @State private var addingToCategoryID: String? = nil
    @State private var newTagName = ""
    @State private var showGenrePicker  = false
    @State private var showLabelPicker  = false
    @State private var showSync         = false

    var body: some View {
        // The header stays put at the top while the tags scroll under it: the track being tagged
        // is always in sight, as when its title was in the bar.
        VStack(spacing: 0) {
            trackHeader
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ratingSection
                    genreSection
                    labelSection
                    if tagDefs.isEmpty {
                        Button { showSync = true } label: {
                            Label("Sync to load your Rekordbox tags", systemImage: "arrow.triangle.2.circlepath")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .padding(.horizontal)
                        .padding(.top, 20)
                    }
                    ForEach(tagDefs.categories) { category in
                        TagSectionView(
                            category: category,
                            trackID: track.id,
                            onAddTag: { addingToCategoryID = category.id }
                        )
                    }
                    Spacer(minLength: 120)   // room for mini player
                }
            }
        }
        .background(Color(.systemGroupedBackground))
        // The title is written once, in the header below, not in the bar as well: the bar had
        // nothing else in it.
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showSync) { SyncView() }
        .alert("Add custom tag", isPresented: Binding(
            get: { addingToCategoryID != nil },
            set: { if !$0 { addingToCategoryID = nil } }
        )) {
            TextField("Tag name", text: $newTagName)
            Button("Add") {
                if let catID = addingToCategoryID {
                    tagDefs.addCustomTag(newTagName, toCategoryID: catID)
                }
                newTagName = ""
                addingToCategoryID = nil
            }
            Button("Cancel", role: .cancel) {
                newTagName = ""
                addingToCategoryID = nil
            }
        }
    }

    // MARK: – Track header

    var trackHeader: some View {
        // Centred, with a larger title: the header is the sheet's title now, so it reads as one.
        VStack(alignment: .center, spacing: 6) {
            // One line, scrolling when too long. A new view per track (the player's sheet
            // follows the track playing), so the scrolling starts over for each title.
            MarqueeText(text: track.title, font: .title2.bold())
                .id(track.id)
            HStack(spacing: 4) {
                Text(track.artist)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                if !track.album.isEmpty {
                    Text("·").foregroundColor(.secondary)
                    Text(track.album)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            // Metadata chips row: genre · label · bpm · key
            HStack(spacing: 6) {
                if !track.genre.isEmpty || !tagStore.tags(for: track.id).genreOverride.isEmpty {
                    let stored = tagStore.tags(for: track.id).genreOverride
                    // Only treat as a real override when it differs from the original
                    let displayGenre = (stored.isEmpty || stored == track.genre) ? track.genre : stored
                    metaChip(displayGenre, icon: "guitars")
                }
                let labelVal = tagStore.tags(for: track.id).labelOverride
                if !labelVal.isEmpty {
                    metaChip(labelVal, icon: "building.2")
                }
                let bpm = track.bpm > 0 ? track.bpm : tagStore.tags(for: track.id).bpm
                if bpm > 0 {
                    metaChip("\(Int(bpm.rounded())) BPM", icon: "metronome")
                }
                let key = tagStore.tags(for: track.id).key
                if !key.isEmpty {
                    metaChip(key, icon: "music.note")
                }
            }
            let total = tagStore.tags(for: track.id).totalCount
            if total > 0 {
                Text("\(total) tag\(total == 1 ? "" : "s") selected")
                    .font(.caption)
                    .foregroundColor(.accentColor)
            }
        }
        .padding(.horizontal)
        .padding(.top, 22).padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .center)
        .background(Color(.secondarySystemGroupedBackground))
    }

    private func metaChip(_ label: String, icon: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9))
            Text(label).font(.caption2)
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Color(.tertiarySystemGroupedBackground))
        .foregroundColor(.secondary)
        .clipShape(Capsule())
    }

    // Key is read-only (imported from Rekordbox) — no editing UI needed.

    // MARK: – Rating section

    var ratingSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Section header
            HStack {
                Text("RATING")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                    .tracking(1)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(.tertiarySystemGroupedBackground))

            VStack(spacing: 10) {
                // My Rating (editable)
                HStack {
                    Text("My Rating")
                        .font(.body)
                    Spacer()
                    StarRatingView(
                        rating: Binding(
                            get: { tagStore.tags(for: track.id).rating },
                            set: { tagStore.setRating($0, forTrack: track.id) }
                        ),
                        interactive: true
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                // Library rating (read-only, only shown if set in Music app)
                if track.libraryRating > 0 {
                    Divider().padding(.leading, 16)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("iTunes / Music")
                                .font(.body)
                            Text("Read-only from your library")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        StarRatingView(rating: .constant(track.libraryRating), interactive: false)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
        .padding(.top, 20)
    }
    // MARK: – Genre section

    var genreSection: some View {
        let storedOverride = tagStore.tags(for: track.id).genreOverride
        // A genre override only counts when it actually differs from the original
        let override = (storedOverride.isEmpty || storedOverride == track.genre) ? "" : storedOverride
        let effectiveGenre = override.isEmpty ? track.genre : override
        let genres = MusicLibrary.shared.genreNames

        return VStack(alignment: .leading, spacing: 0) {
            // Section header
            HStack {
                Text("GENRE")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                    .tracking(1)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(.tertiarySystemGroupedBackground))

            VStack(spacing: 0) {
                // Current genre row — tap to open picker
                Button {
                    showGenrePicker = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(effectiveGenre.isEmpty ? "—" : effectiveGenre)
                                .font(.body)
                                .foregroundColor(override.isEmpty ? .primary : .accentColor)
                            if !override.isEmpty {
                                Text("override")
                                    .font(.caption2)
                                    .foregroundColor(.accentColor.opacity(0.7))
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundColor(.accentColor)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                // Reset row — only when an override is active
                if !override.isEmpty {
                    Divider().padding(.leading, 16)
                    Button {
                        tagStore.setGenreOverride("", forTrack: track.id)
                    } label: {
                        HStack {
                            Text("Reset to original (\(track.genre))")
                                .font(.body)
                                .foregroundColor(.red)
                            Spacer()
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
        .padding(.top, 20)
        .onAppear {
            // Clear any stored override that's identical to the original —
            // it means "same as original" and shouldn't be persisted as a change.
            if !storedOverride.isEmpty && storedOverride == track.genre {
                tagStore.setGenreOverride("", forTrack: track.id)
            }
        }
        .sheet(isPresented: $showGenrePicker) {
            GenrePickerSheet(
                genres: genres,
                current: effectiveGenre,
                original: track.genre
            ) { selected in
                tagStore.setGenreOverride(selected == track.genre ? "" : selected, forTrack: track.id)
            }
        }
    }

    // MARK: – Label section

    /// The user's labels, received at each sync (chosen in the Mac app: Settings › Labels).
    /// Before the first sync: the labels found in the phone's music files.
    static var knownLabels: [String] = UserDefaults.standard.stringArray(forKey: "myLabels")
        ?? Set(MusicLibrary.shared.trackLabels.values.filter { !$0.isEmpty })
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } {
        didSet { UserDefaults.standard.set(knownLabels, forKey: "myLabels") }
    }

    var labelSection: some View {
        let fileLabel      = library.trackLabels[track.id] ?? ""
        let override       = tagStore.tags(for: track.id).labelOverride
        let effectiveLabel = override.isEmpty ? fileLabel : override
        let isOverride     = !override.isEmpty && override != fileLabel
        let isKnown        = effectiveLabel.isEmpty || TrackTagView.knownLabels.contains(effectiveLabel)

        // Picker list: known labels first, then any unknown label already on the track
        var pickerLabels = TrackTagView.knownLabels
        if !effectiveLabel.isEmpty && !TrackTagView.knownLabels.contains(effectiveLabel) {
            pickerLabels.insert(effectiveLabel, at: 0)
        }

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("LABEL")
                    .font(.caption.bold())
                    .foregroundColor(.secondary)
                    .tracking(1)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(.tertiarySystemGroupedBackground))

            VStack(spacing: 0) {
                Button {
                    showLabelPicker = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(effectiveLabel.isEmpty ? "—" : effectiveLabel)
                                .font(.body)
                                .foregroundColor(
                                    effectiveLabel.isEmpty ? .primary
                                    : isKnown ? .accentColor
                                    : .orange
                                )
                            if !effectiveLabel.isEmpty && !isKnown {
                                Text("unknown label — may be residual data")
                                    .font(.caption2)
                                    .foregroundColor(.orange.opacity(0.8))
                            } else if isOverride {
                                Text("override")
                                    .font(.caption2)
                                    .foregroundColor(.accentColor.opacity(0.7))
                            } else if !fileLabel.isEmpty {
                                Text("from file")
                                    .font(.caption2)
                                    .foregroundColor(.secondary.opacity(0.7))
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundColor(.accentColor)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                // Reset row: shown when an override is active and differs from file label
                if isOverride {
                    Divider().padding(.leading, 16)
                    Button {
                        tagStore.setLabelOverride("", forTrack: track.id)
                    } label: {
                        HStack {
                            Text(fileLabel.isEmpty ? "Clear label" : "Reset to file label (\(fileLabel))")
                                .font(.body)
                                .foregroundColor(.red)
                            Spacer()
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                } else if !fileLabel.isEmpty && override.isEmpty {
                    // File label shown, user can clear/override it
                } else if !override.isEmpty {
                    Divider().padding(.leading, 16)
                    Button {
                        tagStore.setLabelOverride("", forTrack: track.id)
                    } label: {
                        HStack {
                            Text("Clear label")
                                .font(.body)
                                .foregroundColor(.red)
                            Spacer()
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .background(Color(.secondarySystemGroupedBackground))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
        .padding(.top, 20)
        .sheet(isPresented: $showLabelPicker) {
            LabelPickerSheet(
                labels: pickerLabels,
                current: effectiveLabel
            ) { selected in
                // No override needed if user picks what file already says
                tagStore.setLabelOverride(selected == fileLabel ? "" : selected, forTrack: track.id)
            }
        }
    }
}

// MARK: – Label picker sheet

struct LabelPickerSheet: View {
    let labels: [String]
    let current: String
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var showAddAlert = false
    @State private var newLabelName = ""

    private var filtered: [String] {
        search.isEmpty ? labels : labels.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    private var withArtwork:    [String] { filtered.filter {  TrackTagView.knownLabels.contains($0) } }
    private var withoutArtwork: [String] { filtered.filter { !TrackTagView.knownLabels.contains($0) } }

    @ViewBuilder
    private func labelRow(_ label: String) -> some View {
        Button {
            onSelect(label)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                LabelArtworkView(labelName: label, size: 32)
                Text(label)
                    .foregroundColor(TrackTagView.knownLabels.contains(label) ? .primary : .orange)
                Spacer()
                if label == current {
                    Image(systemName: "checkmark")
                        .foregroundColor(.accentColor)
                        .font(.system(size: 14, weight: .semibold))
                }
            }
        }
    }

    var body: some View {
        NavigationView {
            List {
                if !withArtwork.isEmpty {
                    Section {
                        ForEach(withArtwork, id: \.self) { labelRow($0) }
                    }
                }
                if !withoutArtwork.isEmpty {
                    Section("Other") {
                        ForEach(withoutArtwork, id: \.self) { labelRow($0) }
                    }
                }
            }
            .searchable(text: $search, prompt: "Search labels")
            .navigationTitle("Select Label")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        newLabelName = search
                        showAddAlert = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .alert("Add label", isPresented: $showAddAlert) {
                TextField("Label name", text: $newLabelName)
                Button("Add") {
                    let name = newLabelName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty {
                        onSelect(name)
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}

// MARK: – Label artwork view

struct LabelArtworkView: View {
    let labelName: String
    let size: CGFloat

    var body: some View {
        if let assetName = KnownLabels.logos[labelName],
           let uiImage = UIImage(named: assetName) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
        } else {
            ZStack {
                Color.purple.opacity(0.15)
                Image(systemName: "building.2")
                    .foregroundColor(.purple.opacity(0.5))
                    .font(.system(size: size * 0.4))
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.2))
        }
    }
}

// MARK: – Genre picker sheet

struct GenrePickerSheet: View {
    let genres: [String]
    let current: String
    let original: String
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var filtered: [String] {
        search.isEmpty ? genres : genres.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationView {
            List(filtered, id: \.self) { genre in
                Button {
                    onSelect(genre)
                    dismiss()
                } label: {
                    HStack {
                        Text(genre)
                            .foregroundColor(.primary)
                        Spacer()
                        if genre == current {
                            Image(systemName: "checkmark")
                                .foregroundColor(.accentColor)
                                .font(.system(size: 14, weight: .semibold))
                        }
                        if genre == original && genre != current {
                            Text("original")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Search genres")
            .navigationTitle("Select Genre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: – Star rating component

struct StarRatingView: View {
    @Binding var rating: Int
    var interactive: Bool = true
    var starCount: Int    = 5

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...starCount, id: \.self) { star in
                Button {
                    // Tap same star again → clear rating
                    rating = (rating == star) ? 0 : star
                    Haptics.selection()
                } label: {
                    Image(systemName: star <= rating ? "star.fill" : "star")
                        .foregroundColor(star <= rating ? .yellow : Color(.systemGray3))
                        .font(.title3)
                }
                .buttonStyle(PressableStyle(scale: 0.8))
                .disabled(!interactive)
            }
        }
        .animation(.easeInOut(duration: 0.1), value: rating)
        // VoiceOver: one control, swipe up / down to change.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rating")
        .accessibilityValue(rating == 0 ? "None" : "\(rating) of \(starCount)")
        .accessibilityAdjustableAction { dir in
            guard interactive else { return }
            switch dir {
            case .increment: rating = min(starCount, rating + 1)
            case .decrement: rating = max(0, rating - 1)
            @unknown default: break
            }
        }
    }
}

// MARK: – Tag section

struct TagSectionView: View {
    let category: TagCategory
    let trackID: String
    let onAddTag: () -> Void

    @ObservedObject private var tagStore = TagStore.shared
    @ObservedObject private var tagDefs  = TagDefinitions.shared

    /// All tags to display: predefined list + any Rekordbox tags that belong
    /// All tags to display: predefined list + any phone-active or rekordbox tags
    /// that belong to this category but aren't in the predefined list.
    private func allTagsToShow() -> [String] {
        let tt = tagStore.tags(for: trackID)
        // All tags currently active in this category's set on the phone
        let activeCategoryTags: Set<String> = tt[category.id]
        // Extra = active tags not in the predefined list (custom / legacy / RB extras)
        let extra = activeCategoryTags.filter { !category.tags.contains($0) }
        return category.tags + extra.sorted()
    }

    private func categoryID(of tag: String) -> String {
        // Quick reverse-lookup from TagDefinitions
        for cat in TagDefinitions.shared.categories {
            if cat.tags.contains(tag) { return cat.id }
        }
        return category.id
    }

    var body: some View {
        let allTags = allTagsToShow()
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader
            ForEach(allTags, id: \.self) { tag in
                let state    = tagStore.tags(for: trackID).state(of: tag)
                let isCustom = tagDefs.isCustom(tag, inCategoryID: category.id)
                TagRowView(tag: tag, state: state, isCustom: isCustom,
                           onDelete: isCustom ? { tagDefs.removeCustomTag(tag, fromCategoryID: category.id) } : nil) {
                    if category.single {
                        tagStore.toggleExclusive(tag: tag, inCategory: category.id, forTrack: trackID)
                    } else {
                        tagStore.toggle(tag: tag, inCategory: category.id, forTrack: trackID)
                    }
                }
                if tag != allTags.last {
                    Divider().padding(.leading, 52)
                }
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
        .padding(.top, 20)
    }

    var sectionHeader: some View {
        HStack {
            Text(category.name.uppercased())
                .font(.caption.bold())
                .foregroundColor(.secondary)
                .tracking(1)
            Spacer()
            Button(action: onAddTag) {
                HStack(spacing: 4) {
                    Image(systemName: "plus.circle")
                    Text("Add").font(.caption)
                }
                .foregroundColor(.accentColor)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.tertiarySystemGroupedBackground))
    }
}

// MARK: – Tag row  (tri-state)

struct TagRowView: View {
    let tag: String
    let state: TagState
    var isCustom: Bool = false
    var onDelete: (() -> Void)? = nil
    let onToggle: () -> Void

    @State private var showDelete = false
    /// Finger down on the row: it highlights at once, like a list row.
    @State private var pressed = false

    var body: some View {
        HStack(spacing: 14) {
            stateIcon
                .font(.title3)
                .animation(.easeInOut(duration: 0.15), value: state == .none)

            Text(tag)
                .foregroundColor(labelColor)
                .font(.body)

            Spacer()

            if showDelete, let onDelete {
                Image(systemName: "minus.circle.fill")
                    .foregroundColor(.red)
                    .font(.title3)
                    .transition(.scale.combined(with: .opacity))
                    .onTapGesture {
                        Haptics.warning()
                        onDelete()
                        showDelete = false
                    }
            } else {
                // "iPhone only" only while the tag hasn't been synced to Rekordbox yet
                if isCustom && state == .phone {
                    Text("iPhone only")
                        .font(.caption2)
                        .foregroundColor(.secondary.opacity(0.7))
                }
                if state == .rekordbox {
                    Text("RB").font(.caption2.bold())
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.green.opacity(0.12))
                        .foregroundColor(.green.opacity(0.8))
                        .clipShape(Capsule())
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .background(showDelete ? Color.red.opacity(0.08) : pressed ? Color(.systemGray5) : Color.clear)
        .onTapGesture {
            showDelete = false
            Haptics.selection()
            onToggle()
        }
        .onLongPressGesture(minimumDuration: 0.4) {
            guard isCustom else { return }
            Haptics.commit()
            withAnimation(Motion.flick) { showDelete.toggle() }
        } onPressingChanged: { down in
            pressed = down
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(state == .none ? "Off" : "On")
    }

    @ViewBuilder
    private var stateIcon: some View {
        switch state {
        case .none:
            Image(systemName: "circle")
                .foregroundColor(Color(.systemGray3))
        case .phone:
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(.green)
        case .rekordbox:
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(.green)
        case .removedFromRekordbox:
            Image(systemName: "circle")
                .foregroundColor(Color(.systemGray3))
        }
    }

    private var labelColor: Color {
        switch state {
        case .none:                 return .primary
        case .phone:                return .green
        case .rekordbox:            return .green
        case .removedFromRekordbox: return .primary
        }
    }
}
