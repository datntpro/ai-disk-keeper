# #105 — 4 vi-catalog asserts fail only inside the Tart VM

This failure does **not** reproduce in PR CI or on a developer Mac, so it is not gated by
`swift test` in `.github/workflows/ci.yml`. It is a VM-environment problem, documented here with the
fix and how to verify it, rather than fixed by weakening the tests (the tests are correct — they catch
a real packaging gap).

## The 4 failing asserts

All four live in `Tests/AIDiskKeeperUITests/Localization/BundleResolutionTests.swift` and all depend on the
**compiled** String Catalog being present in `Bundle.module` as `vi.lproj`:

- `testCatalogCompiledForBothLanguages` — `L10n.availableLanguages` must include `vi`.
- `testLookupFollowsActiveLanguage` — `loc("tier.safe.label")` under `.vi` must be "An toàn", not the English default.
- `testInterpolatedNumbersUseTheAppLanguageNotTheSystemRegion` — the vi lookup resolves to the Vietnamese string.
- `testEveryCatalogLanguageLoadsAnEnglishAndVietnameseBundle` — `Bundle.module.path(forResource: "vi", ofType: "lproj")` must exist.

The raw-JSON lint tests in `CatalogLintTests.swift` keep passing because they read
`Sources/AIDiskKeeperUI/Resources/Localizable.xcstrings` directly and never touch the compiled bundle.
That split is the tell: the source catalog is fine, the **compiled** `vi.lproj` is missing.

## Root cause

`Package.swift` declares:

```swift
resources: [.process("Resources/Localizable.xcstrings")]
```

`.process` on an `.xcstrings` makes SwiftPM compile the String Catalog into `en.lproj` / `vi.lproj` using
`xcstringstool`, which ships **only with a full Xcode**, not the Command Line Tools. Compilation runs only
when the active developer directory is a full Xcode (`xcode-select -p` → `/Applications/Xcode*.app/...`).

CI guards this explicitly:

```yaml
- run: sudo xcode-select -s /Applications/Xcode_26.3.app/Contents/Developer
- run: xcrun --find xcstringstool   # fails loudly if Xcode is not selected
```

Inside the Tart VM (`ghcr.io/cirruslabs/macos-tahoe-xcode:26.3`), Xcode is installed but the admin user's
active developer directory can still be the Command Line Tools. Then `.process` silently skips the catalog
compile, `vi.lproj` is never produced, and exactly those 4 runtime-bundle asserts fail.

## Fix

Before building or testing **inside the VM**, select the full Xcode, same as CI:

```sh
sudo xcode-select -s /Applications/Xcode_26.3.app/Contents/Developer
xcrun --find xcstringstool   # must print a path, not error
```

The durable place for this is the VM test flow (branch `infra/tart-vm-recipe`): have the step that runs
`swift test` select Xcode first, exactly like `ci.yml`. This mirrors CI instead of adding a VM-only code path,
and it changes nothing about the tests or the catalog.

## How to verify (needs a Mac + the Tart VM — cannot run on Linux CI)

1. Reproduce the failure: in a VM whose active dir is the Command Line Tools,
   `cd ~/ai-disk-keeper && swift test --build-system swiftbuild --parallel` → the 4 asserts above fail.
2. Confirm the cause: `xcode-select -p` prints `.../CommandLineTools`; `ls .build/*/AIDiskKeeper_AIDiskKeeperUI.bundle/Contents/Resources/`
   (or the SwiftPM resource bundle) shows no `vi.lproj`.
3. Apply the fix: `sudo xcode-select -s /Applications/Xcode_26.3.app/Contents/Developer`, then
   `xcrun --find xcstringstool` succeeds.
4. Re-run `swift test --build-system swiftbuild --parallel` → `vi.lproj` is now compiled and the 4 asserts pass.

If step 3/4 does **not** fix it, the secondary suspect is the admin user's region producing a different
number grouping separator; pin it with `defaults write NSGlobalDomain AppleLocale en_US` before the run and
re-check `testInterpolatedNumbersUseTheAppLanguageNotTheSystemRegion`. But the compiled-bundle cause above
explains all 4 asserts at once, so verify it first.
