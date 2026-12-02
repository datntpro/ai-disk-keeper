# Entitlements (Pro labels)

v1 public beta locks nothing. `Sources/AIDiskKeeperUI/Entitlements/` holds:

- `ProFeature`: the 13 Pro features (Commercialization plan §3, Pro column). Safety features (audit log, protected paths, Keep, dry-run preview) are never in it.
- `EntitlementProvider` / `PublicBetaEntitlements`: v1 returns `.proFreeDuringBeta` for every feature.
- `Entitlements`: the single seam. Licensing later replaces `Entitlements.provider`; call sites do not change.
- `ProBadge`: display-only "PRO" label ("Pro — free during beta"). It never enables or disables anything.

Rules, enforced by `EntitlementTests` (XCTest, runs in CI):

1. No entitlement or Pro reference in `DiskKeeperCore`, `adk`, `adk-scan`, `AIDiskKeeperUI/Cleanup`, `CleanupCoordinator`, or any `*Model.swift`. The only exception is the badge in `CleanupReviewSheet`.
2. No license code: no `ADK_DEV_UNLOCK`, license keys, activation tokens, keychain or network in the seam.
3. New Pro feature: add a `ProFeature` case, place a `ProBadge` in the view, add `pro.*` strings via a `scripts/l10n/*.vi.py`.
