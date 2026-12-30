<p align="right"><a href="CHANGELOG.md">Русский</a> · <b>English</b></p>

# Changelog

Public builds are distributed through the [official website](https://sokolovmo.ru/multiswitcher/)
and the app's Sparkle updater. Version numbers below refer to those builds, not
GitHub Releases.

## 0.4.7 (81) — 2026-12-30

- Settings pages respond immediately while the sidebar selection moves into place. Keyboard navigation is instant.
- Switch themes on any page. In Appearance, follow the system theme or turn off transitions.
- Resetting remembered layouts now asks for confirmation and keeps pinned layouts.
- Deleting a rule preserves other rules with similar patterns. The rules list refreshes after learning changes. You can retry undoing a learned exclusion if saving fails.

## 0.4.4 (76) — 2026-11-11

- Use a native template menu-bar mark so macOS controls inactive and pressed appearance.
- Unify the sidebar control and app-owned marks with the companion MultiShift app.
- Remove the duplicate Quit card from Advanced settings; standard menu commands remain.

The [validation record](RELEASE-VALIDATION-2026-11-11-REFINEMENTS.md) describes
build checks, distribution signatures, and remaining hands-on acceptance limits.
This is an independent arm64 distribution for macOS 15+, without Apple notarization.

Earlier engineering and release records are preserved in [RELEASE-HISTORY.md](RELEASE-HISTORY.md).
