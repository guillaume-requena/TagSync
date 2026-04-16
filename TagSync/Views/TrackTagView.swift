import SwiftUI

struct TrackTagView: View {
    let track: Track

    @ObservedObject private var tagStore = TagStore.shared
    @ObservedObject private var tagDefs  = TagDefinitions.shared

    @State private var addingToCategoryID: String? = nil
    @State private var newTagName = ""
    @State private var showGenrePicker = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                trackHeader
                ratingSection
                genreSection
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
        .background(Color(.systemGroupedBackground))
        .navigationTitle(track.title)
        .navigationBarTitleDisplayMode(.inline)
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
        VStack(alignment: .leading, spacing: 6) {
            Text(track.title)
                .font(.headline)
                .lineLimit(2)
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
            // Metadata chips row: genre · bpm · key
            HStack(spacing: 6) {
                if !track.genre.isEmpty || !tagStore.tags(for: track.id).genreOverride.isEmpty {
                    let displayGenre = tagStore.tags(for: track.id).genreOverride.isEmpty
                        ? track.genre
                        : tagStore.tags(for: track.id).genreOverride
                    metaChip(displayGenre, icon: "guitars")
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
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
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
        let override = tagStore.tags(for: track.id).genreOverride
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
                Image(systemName: star <= rating ? "star.fill" : "star")
                    .foregroundColor(star <= rating ? .yellow : Color(.systemGray3))
                    .font(.title3)
                    .onTapGesture {
                        guard interactive else { return }
                        // Tap same star again → clear rating
                        rating = (rating == star) ? 0 : star
                    }
            }
        }
        .animation(.easeInOut(duration: 0.1), value: rating)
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
                    if category.id == "energy" {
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
                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                        onDelete()
                        showDelete = false
                    }
            } else {
                if isCustom {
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
        .background(showDelete ? Color.red.opacity(0.08) : Color.clear)
        .onTapGesture {
            showDelete = false
            onToggle()
        }
        .onLongPressGesture(minimumDuration: 0.4) {
            guard isCustom else { return }
            withAnimation(.spring(response: 0.3)) { showDelete.toggle() }
        }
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
