/// The eight real row actions plus the menu-only detail entry.
///
/// Extracted from `project_card.dart` so `project_card.dart` and
/// `project_detail_sheet.dart` both import it instead of importing each other.
/// That breaks the card/detail import cycle: the card shows the sheet and the
/// sheet pops these values, but neither needs the other's widget code.
enum ProjectCardAction {
  open,
  reveal,
  remove,
  favorite,
  changeIcon,
  resetIcon,
  export,
  share,
  cache,
  clearCache,

  /// Menu-only entry that opens the detail sheet. It never reaches the row's
  /// action dispatch: selecting it shows the sheet, and the sheet pops one of
  /// the eight real actions above. Kept out of the eight so the original
  /// semantics stay untouched. The detail sheet's own 「更多」 list excludes it,
  /// so picking 更多 inside the sheet cannot stack a second sheet.
  detail,
}
