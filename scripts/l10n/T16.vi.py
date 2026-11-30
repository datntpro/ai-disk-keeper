# Vietnamese strings for the model-weights scanner. Apply with: scripts/l10n-regen.sh T16
PREFIXES = ("models.",)

VI = {}

PLURALS = {
    "models.explain": {"en": {"one": "Model file; re-downloadable, ~%lld min to fetch", "other": "Model file; re-downloadable, ~%lld min to fetch"},
                       "vi": {"other": "Tệp mô hình; tải lại được, mất khoảng %lld phút để tải"}},
}
