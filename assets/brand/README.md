# Brand assets the app uses

Masters for the Caipora marks that ship in the app or in this README. The full
brand kit (manual, logos, icons, tokens, motion) is kept outside the repository,
next to it, in `caipora-identidade-visual/`.

- `caipora-horizontal-color.*` and `caipora-horizontal-reverse.*`: the signature
  the README header uses, colour on light backgrounds and reverse on dark ones.
- `menubar/`: source of the template glyphs bundled in
  `Sources/CaiporaApp/Resources/` at 1x, 2x and 3x. They are black with alpha;
  the app draws them in the menu bar's own colour, and the paused one carries
  the pause sign.
- `caipora.tokens.json`: the brand palette, for reference. The interface keeps
  the macOS system colours; the one token it uses is the accent, Floresta in
  Light Mode and the pale sage in Dark Mode (`AccentPreset.caipora` in
  `Sources/CaiporaApp/Design/Theme.swift`). Prominent buttons paint their label
  in the dark ink in Dark Mode, because the native style always uses white.

The app icon's source is `assets/caipora-icon.svg`. The bundled
`Resources/AppIcon.png` is the approved 1024 px export, transparent margin
included, and `build.sh` derives the `.icns` from it.
