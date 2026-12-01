VI = {
    "a.hello": "Xin chào",
    "a.count": "%@/%lld đã kiểm tra",
}
PLURALS = {
    "a.items": {"en": {"one": "%lld item", "other": "%lld items"}, "vi": {"other": "%lld mục"}},
}

# every assignment form used under scripts/l10n/*.vi.py
VI.update({
    "b.update": "Cập nhật",
})
VI["b.subscript"] = "Chỉ mục"
WHY = {"b.why": "Lý do"}
WHY.update({"b.whyUp": "Lý do 2"})
PLURALS["b.pl.sub"] = {"en": {"one": "%lld x", "other": "%lld xs"},
                       "vi": {"other": "%lld mục a"}}
PLURALS.update({"b.pl.upd": {"en": {"one": "%lld x", "other": "%lld xs"}, "vi": {"other": "%lld mục b"}}})
